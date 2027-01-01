app [Model, main] {
	assets: "../../../.tmp/rocconstein/packages/assets/main.roc",
	core: "../../../packages/core/main.roc",
	cpu: "../../../.tmp/rocconstein/packages/phys-cpu/main.roc",
	draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
	game: "../../../.tmp/rocconstein/packages/game/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	live: "../../../packages/live/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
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
import core.Template
import core.View
import rocco.Kit
import Phone
import Place

Model : Phone.Model

loop : Frame.Loop(Model)
loop = Kit.loop(Place.spec, "kit", Phone.kit_of)

keep : Ctx.Keep(Model)
keep = Kit.keep(Place.spec, Phone.kit_of)

main = App.{ init!, view, ops, game: loop, keep }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Phone.init!(args, ctx)

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
