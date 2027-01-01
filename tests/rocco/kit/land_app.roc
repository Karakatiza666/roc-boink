app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	input: "../../../.tmp/rocconstein/packages/input/main.roc",
	math: "../../../.tmp/rocconstein/packages/math/main.roc",
	pf: platform "../../../platforms/web/main.roc",
	rb: "../../../.tmp/rocconstein/packages/core/main.roc",
	rocco: "../../../packages/rocco/main.roc",
	samples: "../../../.tmp/rocconstein/tests/samples/main.roc",
	stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	stream: "../../../.tmp/rocconstein/packages/stream/main.roc",
	terrain: "../../../.tmp/rocconstein/packages/terrain/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el]
import rocco.Kit
import Vale

# A game with the ground of `Kit.made_land` and no other optional part, for ../parts.py.
Model : { kit : Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue) }

kit : Lens(Model, Kit(Vale.W, Vale.Act, Vale.Ev, Vale.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Vale.made, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Vale.made, kit) }

view : View(Model)
view = el("canvas", [attr("data-gpu", "vale")], [])
