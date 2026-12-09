app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Ctx

# Milestone M3: forms on a real Blitz document (textsync.txt, signup.txt, radio.txt,
# textarea.txt, placeholder.txt, textedit.txt, focus.txt). The intents of the DVUI suites
# `tests/dvui/scripts/textsync.scm` (typing, the caret across model rewrites, Enter, the
# checkbox the model owns, innermost click wins, a disabled button) and `signup.txt` (a
# validated form whose submit starts a task), in `packages/html`, so the same view runs in
# a browser. `submit` and `change` are Blitz's (our patches 0001 and 0002); the focus moves
# on pointerdown (0003); placeholders paint (0004).
Model : {
	count : I64,
	name : Str,
	submitted : Str,
	agree : Bool,
	row : I64,
	inner : I64,
	email : Str,
	color : Str,
	notes : Str,
	status : Str,
	log : List(Str),
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	count: 0,
	name: "",
	submitted: "",
	agree: False,
	row: 0,
	inner: 0,
	email: "",
	color: "",
	notes: "",
	status: "",
	log: [],
}

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

valid_email : Str -> Bool
valid_email = |e| {
	parts = e.split_on("@")
	match parts {
		[user, host] => user != "" and host.contains(".")
		_ => False
	}
}

ready : Model -> Bool
ready = |m| valid_email(m.email) and m.agree

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; }
	\\#forms > section { padding: 8px; border-bottom: 1px solid #ccc; }
	\\input, textarea, button { font-size: 14px; }
	\\input[type=text], input:not([type]) { width: 200px; padding: 2px 4px; border: 1px solid #888; }
	\\textarea { width: 200px; height: 44px; }
	\\#card { padding: 12px; background: #eef; }
	\\.error { color: rgb(200, 0, 0); }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "forms")],
		[
			el("style", [], [text(css)]),
			# The DVUI textsync intents.
			el(
				"section",
				[attr("id", "sync")],
				[
					el("button", [attr("id", "inc"), attr("type", "button"), Html.on_click(|m| { ..m, count: m.count + 1 })], [text("+1")]),
					el("span", [attr("id", "count")], [text_of(|m| "count ${m.count.to_str()}")]),
					el(
						"form",
						[attr("id", "f"), Html.on_submit(|_, m| { ..m, submitted: m.name, name: "" })],
						[
							el(
								"input",
								[
									attr("id", "name"),
									attr("placeholder", "Your name"),
									Html.prop_of("value", |m| m.name),
									# The model rewrites what was typed: the field follows it.
									Html.on_input(|v, m| { ..m, name: v.with_ascii_uppercased() }),
								],
								[],
							),
						],
					),
					el("p", [attr("id", "greet")], [text_of(|m| "hello ${m.name}")]),
					el("p", [attr("id", "submitted")], [text_of(|m| m.submitted)]),
					el(
						"label",
						[attr("id", "agree-label")],
						[
							el("input", [attr("id", "agree"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.agree), Html.on("change", |v, m| note({ ..m, agree: v == "true" }, "agree ${v}"))], []),
							text("I agree"),
						],
					),
					el(
						"div",
						[attr("id", "card"), Html.on_click(|m| { ..m, row: m.row + 1 })],
						[el("button", [attr("id", "inner"), attr("type", "button"), Html.on_click(|m| { ..m, inner: m.inner + 1 })], [text("inner")])],
					),
					el("p", [attr("id", "clicks")], [text_of(|m| "row ${m.row.to_str()} inner ${m.inner.to_str()}")]),
					el("button", [attr("id", "off"), attr("type", "button"), attr("disabled", ""), Html.on_click(|m| { ..m, count: m.count + 100 })], [text("off")]),
				],
			),
			# The DVUI signup intents: a validated form; the submit starts a task.
			el(
				"section",
				[attr("id", "signup")],
				[
					el(
						"form",
						[
							attr("id", "signup-form"),
							Html.on_submit_run(
								|_, m| { ..m, status: "sending" },
								|_, io| {
									io.sleep!(50)?
									io.write!(|m| { ..m, status: "sent to ${m.email} (${m.color})" })
									Ok({})
								},
							),
						],
						[
							el("input", [attr("id", "email"), attr("placeholder", "you@example.org"), Html.prop_of("value", |m| m.email), Html.on_input(|v, m| { ..m, email: v })], []),
							Html.show(|m| m.email != "" and !valid_email(m.email), el("p", [class("error")], [text("Not an email")])),
							el(
								"div",
								[attr("id", "colors")],
								[
									radio("red"),
									radio("green"),
									radio("blue"),
								],
							),
							el(
								"textarea",
								[attr("id", "notes"), attr("placeholder", "Notes"), Html.prop_of("value", |m| m.notes), Html.on_input(|v, m| { ..m, notes: v }), Html.on("change", |v, m| note(m, "notes change ${v}"))],
								[],
							),
							el("button", [attr("id", "send"), Html.bool_of("disabled", |m| !ready(m))], [text("Sign up")]),
						],
					),
					el("p", [attr("id", "status")], [text_of(|m| m.status)]),
					el("p", [attr("id", "color")], [text_of(|m| m.color)]),
				],
			),
			# Focus, blur and change in order, a label that focuses its field.
			el(
				"section",
				[attr("id", "focusing")],
				[
					el(
						"label",
						[attr("id", "first-label")],
						[
							text("First "),
							el(
								"input",
								[
									attr("id", "first"),
									Html.on("focus", |v, m| note(m, "focus ${v}")),
									Html.on("blur", |v, m| note(m, "blur ${v}")),
									Html.on("change", |v, m| note(m, "change ${v}")),
								],
								[],
							),
						],
					),
					el("button", [attr("id", "go"), attr("type", "button"), Html.on("pointerdown", |_, m| note(m, "down")), Html.on_click(|m| note(m, "click"))], [text("Go")]),
					el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
				],
			),
		],
	)

radio : Str -> View(Model)
radio = |c|
	el(
		"label",
		[attr("id", "${c}-label")],
		[
			el("input", [attr("id", c), attr("type", "radio"), attr("name", "color"), Html.bool_of("checked", |m| m.color == c), Html.on("change", |v, m| note({ ..m, color: c }, "${c} ${v}"))], []),
			text(c),
		],
	)
