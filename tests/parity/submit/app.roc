app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# KB2 and KB9: implicit submission by Enter and the `required` check that blocks a submit
# (tests/parity/specs/submit_enter.scm and submit_required.scm), one app on the web and Blitz
# hosts. Each form logs its `submit` and each button its `click`; `#clear` empties the log.
Model : { log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "" }

add = |m, entry| { log: if m.log == "" entry else "${m.log} ${entry}" }

form = |id, attrs, children| el("form", [attr("id", id), Html.on_submit(|_, m| add(m, "${id}.submit"))].concat(attrs), children)

button = |id, attrs| el("button", [attr("id", id), Html.on_click(|m| add(m, "${id}.click"))].concat(attrs), [text(id)])

field = |id, attrs| el("input", [attr("id", id)].concat(attrs), [])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("style", [], [text("form { margin: 4px 0; } input, button { margin: 0 2px; }")]),
			el("button", [attr("id", "clear"), Html.on_click(|_| { log: "" })], [text("clear")]),
			el("p", [attr("id", "log")], [text_of(|m| if m.log == "" "none" else m.log)]),
			# KB2: the default button is disabled.
			form("dis", [], [field("dis-t", [attr("type", "text")]), button("dis-go", [attr("disabled", "")])]),
			# One field with no type and no button; two of them.
			form("one", [], [field("one-t", [])]),
			form("two", [], [field("two-a", []), field("two-b", [])]),
			# A login form: two typed fields and a submit button.
			form("login", [], [field("login-user", [attr("type", "text")]), field("login-pass", [attr("type", "password")]), button("login-go", [])]),
			# The default button is the first submit button in tree order.
			form("first", [], [field("first-t", [attr("type", "text")]), button("first-x", [attr("type", "button")]), button("first-a", []), button("first-b", [])]),
			# ... also one outside the form, by its `form` attribute.
			form("outer", [], [field("outer-t", [attr("type", "text")])]),
			button("outer-go", [attr("form", "outer")]),
			# Enter in a checkbox, a radio button, a range and a date.
			form(
				"keys",
				[],
				[
					field("keys-c", [attr("type", "checkbox")]),
					field("keys-r", [attr("type", "radio"), attr("name", "kr")]),
					field("keys-g", [attr("type", "range")]),
					field("keys-d", [attr("type", "date")]),
					button("keys-go", []),
				],
			),
			# No button: a checkbox does not submit, the only text field does.
			form("nobtn", [], [field("nobtn-t", [attr("type", "text")]), field("nobtn-c", [attr("type", "checkbox")])]),
			# KB9: required fields.
			form(
				"req",
				[],
				[
					field("req-name", [attr("required", "")]),
					field("req-agree", [attr("type", "checkbox"), attr("required", "")]),
					field("req-r1", [attr("type", "radio"), attr("name", "rr"), attr("required", "")]),
					field("req-r2", [attr("type", "radio"), attr("name", "rr")]),
					button("req-go", []),
				],
			),
			form("nov", [attr("novalidate", "")], [field("nov-t", [attr("required", "")]), button("nov-go", [])]),
			form("fnv", [], [field("fnv-t", [attr("required", "")]), button("fnv-go", []), button("fnv-skip", [attr("formnovalidate", "")])]),
		],
	)
