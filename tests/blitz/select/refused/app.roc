app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# DF1 and JF1d (tests/blitz/select/refused.scm): what a select shows after a choice that a
# handler answered (rule B). `#keep`'s own `change` handler refuses every choice, `#fix`'s writes
# "c" for any choice, `#free` has no handler and no value hole, and `#wrap`'s handler is on the
# element around it (it refuses too, but does not answer the select's edit).
Model : { keep : Str, fix : Str, wrap : Str, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { keep: "a", fix: "a", wrap: "a", log: "" }

abc = [
	el("option", [attr("value", "a")], [text("apple")]),
	el("option", [attr("value", "b")], [text("banana")]),
	el("option", [attr("value", "c")], [text("cherry")]),
]

line = |kid| el("div", [], [kid])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			line(el("select", [attr("id", "keep"), Html.prop_of("value", |m| m.keep), Html.on("change", |v, m| { ..m, log: "keep ${v}" })], abc)),
			el("p", [attr("id", "keepm")], [text_of(|m| m.keep)]),
			line(el("select", [attr("id", "fix"), Html.prop_of("value", |m| m.fix), Html.on("change", |_, m| { ..m, fix: "c" })], abc)),
			el("p", [attr("id", "fixm")], [text_of(|m| m.fix)]),
			line(el("select", [attr("id", "free")], abc)),
			el("div", [Html.on("change", |v, m| { ..m, log: "wrap ${v}" })], [el("select", [attr("id", "wrap"), Html.prop_of("value", |m| m.wrap)], abc)]),
			el("p", [attr("id", "log")], [text_of(|m| m.log)]),
		],
	)
