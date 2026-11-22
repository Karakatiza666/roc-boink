app [Model, init!, ops, view] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	pf: platform "../platforms/shpadoinkle/main.roc",
}

import html.Html exposing [attr, el, on_click, on_click_with, scope, switch, text, text_of]
import core.View
import core.Ctx
import core.Template

# Label scopes and a reply (tests/e2e/scopes_test.roc, docs/SHPADOINKLE_WRITES.md 3.1
# and section 7, W2). `go` is in the scope `x`: it shows the "on" branch and starts a
# timer whose reply writes `x.y`. The branch compiles after the handler ran and is the
# first to read the path `x.y` (`/x.y`), so on a host with sets the reply must make its
# mask from its write set when it is applied, not when the handler ran: else its
# refresh skips the new hole and `#y` stays "0".
Model : { x : { y : I64, on : Bool }, n : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { x: { y: 0, on: False }, n: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope(
				"x",
				el(
					"div",
					[],
					[
						el("button", [attr("id", "go"), on_click_with(go!)], [text("go")]),
						switch(|m| if m.x.on "on" else "off", branch),
					],
				),
			),
			scope("n", el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())])),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, n: m.n + 1 }).writes("n")], [text("inc")]),
		],
	)

go! : Model, Ctx(Model) => Model
go! = |m, ctx| {
	ctx.after!(40, |v| { ..v, x: { ..v.x, y: v.x.y + 1 } })
	{ ..m, x: { ..m.x, on: True } }
}

branch : Str -> View(Model)
branch = |key|
	if key == "on" {
		el("p", [attr("id", "y")], [scope("/x.y", text_of(|m| m.x.y.to_str()))])
	} else {
		el("i", [], [text("off")])
	}

# The view lowered as it is, for the platform flavors that take an op list (scripts/l3-sets.sh).
ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = |cx| Template.lower(view, cx)
