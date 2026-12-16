# TH2: the pure `TestHost.fire_on` refuses a handler that takes a Ctx. The `#swap` handler is
# the one boink makes for `rows = rows.swap(0, 2)` in tests/boink/edits/Edits.boink: it
# reports its edit with `Ctx.edit!`, so it is a `With` handler. This program must crash in
# `fire_on` with that message (fire_on_refuse.code holds its exit code). A `fire_on` that
# skips the handler prints the model it kept and exits 0.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
}

import pf.Stdout
import core.Attr
import core.Ctx
import core.TestHost
import core.View

Model : { rows : List(U64) }

# `rows = rows.swap(0, 2)`: the bounds check, the report, then the write.
swap : Attr(Model)
swap = On(
	"click =rows",
	4,
	With(
		|m, _env, _d, _ev, ctx| {
			if 0 < m.rows.len() and 2 < m.rows.len() {
				Ctx.edit!(ctx, "swap", "0 2")
				{ rows: m.rows.swap(0, 2) ?? m.rows }
			} else {
				m
			}
		},
	),
)

view : View(Model)
view = View.el("main", [], [View.el("button", [Static("id", "swap"), swap], [View.text("swap")])])

main! = |args| {
	# The rows from the arguments, so the compiler cannot run the step before the run.
	rows = if (args.len() > 5) [9, 8, 7] else [1, 2, 3]
	h = TestHost.start(view, { rows: rows }).fire_on("#swap", 0, "click", "")
	Stdout.line!("kept: ${Str.inspect(h.model().rows)}")
}
