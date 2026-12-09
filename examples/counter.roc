app [Model, main] {
	pf: platform "../platforms/web/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	spec: "../packages/spec/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx
import spec.Native
import "counter/specs/counter.scm" as counter_spec : Str

# The smallest app on the block host: one hole, two handlers.
Model : { count : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "increment"), on_click(|m| { count: m.count + 1 })], [text("+")]),
			text_of(|m| m.count.to_str()),
			el("button", [attr("id", "decrement"), on_click(|m| { count: m.count - 1 })], [text("-")]),
		],
	)

# The counter spec (docs/BOINK_SPECS.md) on the test host: `roc test examples/counter.roc`.
# A failing step prints the verdict lines.
expect {
	report = Native.check(counter_spec, view, { count: 0 })
	if !report.ok {
		dbg Native.text(report)
	}
	report.ok
}
