app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	input: "../../packages/input/main.roc",
	macos: "../../.tmp/roc-boink/packages/macos/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/macos/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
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
import Dots
import Page

# `examples/dots` of rocconstein as an app of the Mac. scripts/macos.sh games puts this file and
# Page.boink over a copy of the example.
Model : Page.Model

loop : Frame.Loop(Model)
loop = Frame.loop(RoccoFrame.spec(Dots.spec.canvas, "kit", Dots.spec.game), Page.whole, turn, |m| Kit.out(m.kit))

turn : Model, Frame.Input -> Model
turn = |m, i| { kit: Kit.turn(Dots.spec, m.kit, i), audio: i.audio.status, shown: m.shown }

main = App.{ init!, view, ops, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Dots.spec, Page.kit_of), audio: Off, shown: "" }

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
