app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The frame counter spec app (tests/spec/specs/frame_stats.scm). The command list has the
# contract word only, so no GPU is used. It is kept in the world and reset each frame; after
# #hold the step also keeps the bytes of the turn, so the list has a holder too many and the
# next reset copies it. #show copies the last `FrameStats` report into the page.
Game : { list : Encoder, old : List(U8), hold : Bool, moved : Bool, allocs : U32, bytes : U32 }

Model : { game : Game, shown : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	game: { list: Encoder.new({}), old: [], hold: Bool.False, moved: Bool.False, allocs: 0, bytes: 0 },
	shown: "",
}

step : Game, Frame.Input -> Game
step = |g0, input| {
	g = input.reports.fold(
		g0,
		|w, r|
			match r {
				FrameStats(s) => { ..w, moved: s.commands_moved, allocs: s.allocs, bytes: s.bytes }
				_ => w
			},
	)
	next = { ..g, list: g.list.reset() }
	if (next.hold) { ..next, old: next.list.bytes() } else next
}

out : Game -> Frame.Out
out = |g| { commands: g.list.bytes(), changed: 0, run: Continue, on_arrival: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "hold"), on_click_with(|m, _| { ..m, game: { ..m.game, hold: Bool.True } })], [text("hold")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m.game) })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)

line : Game -> Str
line = |g| {
	moved = if (g.moved) "moved" else "kept"
	counted = if (g.allocs > 0 and g.bytes > 0) "allocates" else "no counts"
	"${moved}; ${counted}"
}
