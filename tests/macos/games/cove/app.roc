app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	input: "../../packages/input/main.roc",
	macos: "../../.tmp/roc-boink/packages/macos/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/macos/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	save: "../../packages/save/main.roc",
	scene: "../../packages/scene/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Template
import core.View
import rocco.Kit
import rocco.RoccoFrame
import Cove
# Not used: `roc check` and `roc build` of nightly 12-28 crash in `monotype` without it.
import game.Bodies
import CoveSave
import Page

# `examples/cove` of rocconstein as an app of the Mac, with a save and a load. scripts/macos.sh games
# puts this file and Page.boink over a copy of the example.
Model : Page.Model

loop : Frame.Loop(Model)
loop = Frame.loop(RoccoFrame.spec(Cove.spec.canvas, "kit", Cove.spec.game), Page.whole, turn, |m| Kit.out(m.kit))

turn : Model, Frame.Input -> Model
turn = |m, i| {
	next = CoveSave.turn({ kit: m.kit, file: m.file, note: m.note, saved: m.saved }, i)
	{ kit: next.kit, file: next.file, note: next.note, saved: next.saved, audio: i.audio.status, shown: m.shown }
}

main = App.{ init!, view, ops, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Cove.spec, Page.kit_of), file: Idle, note: "", saved: "", audio: Off, shown: "" }

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
