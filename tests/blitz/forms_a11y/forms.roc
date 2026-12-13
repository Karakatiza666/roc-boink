app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, on_click_with, on_input, text, text_of]
import core.Ctx
import core.View

# The form accessibility of the Blitz host (FM5): what a generated form writes by hand. Each field
# has `aria-invalid` (once its issue shows) and `aria-describedby` to an always-present message
# element. A failed submit moves the focus to the first invalid field with
# `ctx.focus!("[aria-invalid=\"true\"]")`, and a field by its id with `ctx.focus!("#email")`.
Model : { name : Str, email : Str, age : Str, shown : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", email: "", age: "", shown: Bool.False }

# The issue of a field, "" when it is valid.
issue : Model, Str -> Str
issue = |m, id|
	match id {
		"name" => if (m.name == "") "Name is required" else ""
		"email" => if (m.email.contains("@")) "" else "Email needs an @"
		_ => if (m.age.to_utf8().all(|b| b >= '0' and b <= '9')) "" else "Age is a number"
	}

invalid : Model, Str -> Str
invalid = |m, id| if (m.shown and issue(m, id) != "") "true" else "false"

field : Str, (Str, Model -> Model) -> View(Model)
field = |id, set|
	el(
		"div",
		[],
		[
			el("input", [attr("id", id), attr("aria-label", id), attr("aria-describedby", "${id}-msg"), attr_of("aria-invalid", |m| invalid(m, id)), on_input(set)], []),
			el("small", [attr("id", "${id}-msg"), attr("aria-live", "polite")], [text_of(|m| if (m.shown) issue(m, id) else "")]),
		],
	)

view : View(Model)
view =
	el(
		"form",
		[attr("novalidate", "")],
		[
			field("name", |v, m| { ..m, name: v }),
			field("email", |v, m| { ..m, email: v }),
			field("age", |v, m| { ..m, age: v }),
			el(
				"button",
				[
					attr("id", "submit"),
					attr("type", "button"),
					on_click_with(
						|m, ctx| {
							ctx.focus!("[aria-invalid=\"true\"]")
							{ ..m, shown: Bool.True }
						},
					),
				],
				[text("Send")],
			),
			el(
				"button",
				[
					attr("id", "to-email"),
					attr("type", "button"),
					on_click_with(
						|m, ctx| {
							ctx.focus!("#email")
							m
						},
					),
				],
				[text("Email")],
			),
		],
	)
