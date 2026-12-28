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
import html.Html exposing [attr, el, on_click_with, text]

# A part of the model that the host gets a hold of in a turn of the frame loop
# (tests/spec/specs/frame_share.scm, frame_share_now.scm). `bytes` is also in `deep`, so it has two
# holders in the model. After #share the command list is a slice of `bytes`: the host is a third
# holder, and a turn sees that. After #swap one step also empties `deep`: `bytes` still has two
# holders, but one is the host. So a turn that only counts holders sees no change. The slice is the
# contract word alone, so no GPU is used.
Game : { bytes : List(U8), deep : List({ inner : List(U8) }), share : Bool, swap : Bool }

Model : { game : Game }

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	# Not a constant, which has no count of holders.
	bytes = [0, 0, 0, 0, 1, 0, 0].append(if (flags == "never") 1 else 0)
	{ game: { bytes, deep: [{ inner: bytes }], share: Bool.False, swap: Bool.False } }
}

step : Game, Frame.Input -> Game
step = |g, _input| if (g.swap) { ..g, deep: [] } else g

out : Game -> Frame.Out
out = |g| { commands: if (g.share) g.bytes.sublist({ start: 4, len: 4 }) else Encoder.new({}).bytes(), changed: 0, run: Continue, on_arrival: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "share"), on_click_with(|m, _| { ..m, game: { ..m.game, share: Bool.True } })], [text("share")]),
			el("button", [attr("id", "swap"), on_click_with(|m, _| { ..m, game: { ..m.game, share: Bool.True, swap: Bool.True } })], [text("swap")]),
		],
	)
