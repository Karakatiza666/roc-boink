app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
	random: "https://github.com/niclas-ahden/roc-prng/releases/download/0.4.0/C3JpBYoPwC9SN5aweoh1Dux2K3iy4vfMTdAsWooE1HF5.tar.zst",
}

import core.App
import core.View
import core.Ctx
import core.Template
import random.Random
import Bench

# The js-framework-benchmark table app (examples/jsbench_l3/app.roc) from a template:
# Bench.boink, compiled by boink (zig/boink/) to Bench.roc (docs/TEMPLATES_DESIGN.md).
# The rows are `{#each ... select={selected}}`, the `each_sel` of layer 3.
Model : Bench.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [], selected: "", next_id: 1, seed: Random.seed(42) }

view : View(Model)
view = Bench.view

# The op list (`main` gives it; the platform runs it in place of lowering `view`).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Bench.ops

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
