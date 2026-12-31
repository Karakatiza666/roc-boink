app [Model, main] {
	areas: "../../../.tmp/rocconstein/packages/areas/main.roc",
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	debug: "../../../.tmp/rocconstein/packages/debug/main.roc",
	devmode: "../../../packages/devmode/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	game: "../../../.tmp/rocconstein/packages/game/main.roc",
	html: "../../../packages/html/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	live: "../../../packages/live/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	navgrid: "../../../.tmp/rocconstein/packages/navgrid/main.roc",
	navmesh: "../../../.tmp/rocconstein/packages/navmesh/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	save: "../../../.tmp/rocconstein/packages/save/main.roc",
	scene: "../../../.tmp/rocconstein/packages/scene/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	terrain: "../../../.tmp/rocconstein/packages/terrain/main.roc",
	text: "../../../.tmp/rocconstein/packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import rocco.Kit
import Walk

Model : { kit : Kit(Walk.W, Walk.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Walk.W, Walk.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Walk.spec, "kit", kit)

keep : Ctx.Keep(Model)
keep = Kit.keep(Walk.spec, kit)

main = App.{ init!, view, game: loop, keep }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Walk.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "field"), attr("tabindex", "0"), attr("style", "width: 640px; height: 360px; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| Walk.status(m.kit)))]),
		],
	)
