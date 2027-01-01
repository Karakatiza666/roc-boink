app [Model, main] {
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	cpu: "../../../.tmp/rocconstein/packages/phys-cpu/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	game: "../../../.tmp/rocconstein/packages/game/main.roc",
	html: "../../../packages/html/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	sound: "../../../.tmp/rocconstein/packages/sound/main.roc",
	samples: "../../../.tmp/rocconstein/tests/samples/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	text: "../../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click, on_click_run, text, text_of]
import rocco.Kit
import Cove

# The game of Cove.roc on a page, with its packs, for web.mjs.
Model : { kit : Kit(Cove.W, Cove.Act, Cove.Ev, Cove.Cue) }

kit : Lens(Model, Kit(Cove.W, Cove.Act, Cove.Ev, Cove.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Cove.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Cove.spec, kit) }

again! : Io(Model) => Try({}, [Canceled])
again! = |io| {
	Kit.restart!(io, Cove.spec, kit)
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 640px; height: 360px; display: block")], []),
			el("p", [attr("id", "score")], [Html.scope("kit.game.user.loot", text_of(|m| "loot ${m.kit.game.user.loot.to_str()}"))]),
			el("button", [attr("id", "later"), on_click(|m| { kit: m.kit.want({ owner: 1, pack: Cove.later_pack, priority: 1 }) })], [text("later")]),
			el("button", [attr("id", "again"), on_click_run(|m| m, again!)], [text("again")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else if (k.library.state(Cove.later_pack) == Ready) "ready with later" else "ready"
		Failed(why) => "failed: ${why}"
	}
