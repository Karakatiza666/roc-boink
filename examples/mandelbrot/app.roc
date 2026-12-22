app [Model, main] {
	bigfloat: "../../packages/bigfloat/main.roc",
	core: "../../packages/core/main.roc",
	floatexp: "../../packages/floatexp/main.roc",
	html: "../../packages/html/main.roc",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Worker
import Explorer
import Mandelbrot

# A deep-zoom Mandelbrot (docs/design/gpu-worker-design.md 8.5): packages/mandelbrot draws into
# a GPU canvas, a `core.Worker` job computes the reference orbit, and a new view cancels the
# render of the old one (`latest!`). Explorer.roc holds the tasks; Mandelbrot.boink the page.
Model : Mandelbrot.Model

main = App.{ init!, view, ops, jobs: [Worker.entry(Explorer.orbit_job)] }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mandelbrot.init!(flags, ctx)

view : View(Model)
view = Mandelbrot.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mandelbrot.ops
