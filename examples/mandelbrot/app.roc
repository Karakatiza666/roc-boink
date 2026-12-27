app [Model, main] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
	core: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-core-9hqsWxPftiNhrMC8VG1Sbwwc3pF58W48726KHk7h1jtR.tar.zst",
	explorer: "explorer/main.roc",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst",
	html: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-html-8sfhjHvUthUeEJP5YSrSJTmRo2YY6WeEHp693E1RwpkU.tar.zst",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-web-HqafKUVJD1rk7aqwWFxKjh5PmPwYun8XiHDJqsyNPr6N.tar.zst",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Worker
import explorer.Explorer
import Mandelbrot

# A deep-zoom Mandelbrot (docs/design/gpu-worker-design.md 8.5): packages/mandelbrot draws into
# a GPU canvas, a `core.Worker` job computes the reference orbit, and a drag or a zoom moves
# the old picture and then goes on from its pixels. explorer/Explorer.roc holds the tasks and Mandelbrot.boink
# the page; examples/blitz/mandelbrot uses both (its copy of the page is byte for byte this one).
Model : Mandelbrot.Model

main = App.{ init!, view, ops, jobs: [Worker.entry(Explorer.orbit_job), Worker.entry(Explorer.table_job)], keep: Explorer.keep }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mandelbrot.init!(flags, ctx)

view : View(Model)
view = Mandelbrot.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mandelbrot.ops
