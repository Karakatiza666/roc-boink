app [Model, main] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.2/GF5UGP98BN1RekecLkpGTx2zDgpSQf1UxWozovFeMk2i.tar.zst",
	core: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-core-9hqsWxPftiNhrMC8VG1Sbwwc3pF58W48726KHk7h1jtR.tar.zst",
	explorer: "../../mandelbrot/explorer/main.roc",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.1/A8bKnpcZ6uxcRnyEDW9kecojKZVj9k24k4KpfaWsEdqm.tar.zst",
	html: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-html-8sfhjHvUthUeEJP5YSrSJTmRo2YY6WeEHp693E1RwpkU.tar.zst",
	mandelbrot: "../../../packages/mandelbrot/main.roc",
	pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-blitz-83qpGBWV3s4u7vC96oExydFqbaRTTDsyTmaDrdMxwBNG.tar.zst",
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

main = App.{ init!, view, ops, jobs: [Worker.entry(Explorer.orbit_job), Worker.entry(Explorer.table_job)], keep: Explorer.keep }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { ..Mandelbrot.init!(flags, ctx), native: Bool.True }

view : View(Model)
view = Mandelbrot.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mandelbrot.ops
