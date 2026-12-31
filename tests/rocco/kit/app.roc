app [Model, main] {
	core: "../../../packages/core/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	html: "../../../packages/html/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	sound: "../../../.tmp/rocconstein/packages/sound/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	text: "../../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.Saves
import core.View
import html.Html exposing [attr, el, on_click_run, text, text_of]
import rocco.Kit
import stage.Stage
import Dots

# The game of Dots.roc on a page, for web.mjs. The page gives the flag "pack" for the game whose
# pack the server does not have, and "held" for a world that `start` captures.
Model : { kit : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue) }

kit : Lens(Model, Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Dots.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { kit: Kit.start!(ctx, if (flags == "pack") packed else if (flags == "held") held(flags) else Dots.spec, kit) }

# `start` gives a world that it captures. The load must not keep it, or the first write copies the world.
held : Str -> Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
held = |flags| {
	world = Dots.start(flags.count_utf8_bytes() * 160)
	{ ..Dots.spec, start: |_| world }
}

packed : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
packed = { canvas: "board", picture: Stage.flat, keys: Dots.spec.keys, game: Dots.spec.game, start: Dots.spec.start, show: Dots.spec.show, packs: Kit.packs([{ id: 7, ids: 1 }]) }

# Save the score, then add it to the score of the game.
save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	k = io.focus(kit)
	n = k.read!(|x| x.game.user.score)
	bytes = match Kit.save!(k, "score", [n.to_u8_wrap()]) {
		Ok({}) => Saves.read!(io, "score") ?? []
		Err(_) => []
	}
	k.write!(|x| Kit.play(x, Dots.spec, { ..Kit.world(x), score: 100 + (bytes.first() ?? 0).to_u64() }))
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 640px; height: 360px; display: block")], []),
			el("p", [attr("id", "score")], [Html.scope("kit.game.user.score", text_of(|m| "score ${m.kit.game.user.score.to_str()}"))]),
			el("button", [attr("id", "save"), on_click_run(|m| m, save!)], [text("save")]),
			el("p", [attr("id", "status")], [Html.scope("kit.status", text_of(|m| status(m.kit)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault == "") "ready" else k.fault
		Failed(why) => "failed: ${why}"
	}
