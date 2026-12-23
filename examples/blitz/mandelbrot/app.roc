app [Model, main] {
	bigfloat: "../../../packages/bigfloat/main.roc",
	core: "../../../packages/core/main.roc",
	explorer: "../../mandelbrot/explorer/main.roc",
	floatexp: "../../../packages/floatexp/main.roc",
	html: "../../../packages/html/main.roc",
	mandelbrot: "../../../packages/mandelbrot/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Worker
import explorer.Explorer
import Mandelbrot

# The deep-zoom Mandelbrot of examples/mandelbrot on Blitz. The page (Mandelbrot.boink, byte for
# byte the same as the web one; change both) and the tasks (examples/mandelbrot/explorer) are
# shared; this file names the platform. The GPU kernels draw on the window's device, the
# reference orbit is a `core.Worker` job on a job thread.
Model : Mandelbrot.Model

main = App.{ init!, view, ops, jobs: [Worker.entry(Explorer.orbit_job)] }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { ..Mandelbrot.init!(flags, ctx), native: Bool.True }

view : View(Model)
view = Mandelbrot.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mandelbrot.ops
