app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# tests/dvui/specs/frame_cpu.scm: the `cpu_ns` of the FrameStats report, which only the spec host
# fills. The command list has the contract word only, so no GPU is used.
Game : { list : Encoder, cpu_ns : U64, work : U64 }

Model : { game : Game, shown : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: { list: Encoder.new({}), cpu_ns: 0, work: 0 }, shown: "" }

step : Game, Frame.Input -> Game
step = |g0, input| {
	g = input.reports.fold(
		g0,
		|w, r|
			match r {
				FrameStats(s) => { ..w, cpu_ns: s.cpu_ns }
				_ => w
			},
	)
	{ ..g, list: g.list.reset(), work: work(g.work) }
}

# Some microseconds of work for each turn: the monotonic clock of macOS counts whole
# microseconds.
work : U64 -> U64
work = |seed| {
	var $h = seed
	var $i = 0
	while $i < 20_000 {
		$h = ($h * 31 + $i) % 1_000_003
		$i = $i + 1
	}
	$h
}

out : Game -> Frame.Out
out = |g| { commands: g.list.bytes(), changed: 0, run: Continue, on_arrival: Bool.False }

# A turn takes under one second, and no turn of this app takes no time.
line : Game -> Str
line = |g| if (g.cpu_ns > 0 and g.cpu_ns < 1_000_000_000) "timed" else "untimed ${g.cpu_ns.to_str()}"

view : View(Model)
view =
	el(
		"column",
		[],
		[
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m.game) })], [text("show")]),
			el("label", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)
