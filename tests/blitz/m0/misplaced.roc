app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, remove_if, text, text_of]
import core.View
import core.Ctx

# MP1: an item action outside its list (BOINK_CONSOLIDATE MP1). `remove_if` here is in no
# `each`, so the checked lowering gives it op 15 and the HTML compiler tells the host, which
# reports it once with the check on (tests/blitz/m0/misplaced.txt). The button's own click
# handler still works: the action does nothing, and nothing else changes.
Model : { n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "go"), on_click(|m| { n: m.n + 1 }), remove_if("click", |_, m| m.n > 5)], [text("go")]),
			el("span", [attr("id", "n")], [text_of(|m| m.n.to_str())]),
		],
	)
