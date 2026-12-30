app [Model, main] {
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	cpu: "../../../.tmp/rocconstein/packages/phys-cpu/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	game: "../../../.tmp/rocconstein/packages/game/main.roc",
	html: "../../../packages/html/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	live: "../../../packages/live/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	save: "../../../.tmp/rocconstein/packages/save/main.roc",
	scene: "../../../.tmp/rocconstein/packages/scene/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	text: "../../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import rocco.Kit
import Place

Model : { kit : Kit(Place.W, Place.Act, Place.Ev, Place.Cue) }

kit : Lens(Model, Kit(Place.W, Place.Act, Place.Ev, Place.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Place.spec, "kit", kit)

keep : Ctx.Keep(Model)
keep = Kit.keep(Place.spec, kit)

main = App.{ init!, view, game: loop, keep }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Place.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "yard"), attr("tabindex", "0"), attr("style", "width: 640px; height: 360px; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| Place.status(m.kit)))]),
		],
	)
