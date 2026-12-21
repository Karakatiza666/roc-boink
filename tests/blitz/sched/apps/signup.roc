app [Model, main] {
	pf: platform "../../../../platforms/blitz/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import pf.Args
import core.View
import core.Ctx
import core.Io
import core.Http
import core.Codec

# examples/dvui/signup_l3/signup.roc with an html view (tests/dvui/sched/signup.scm). The model,
# the handlers and the task are the DVUI example's, unchanged. View: slider -> input
# type=range (the value as text), select -> select with options, checkbox with a text ->
# label with the input and the text, styles dropped.
Model : { api : Str, name : Str, email : Str, age : F64, country : Str, agree : Bool, status : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { api: Args.first_or(args, "https://api.example.com"), name: "", email: "", age: 30, country: "ua", agree: False, status: "" }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"div",
				[],
				[
					field("Name", el("input", [attr("id", "name"), Html.prop_of("value", |m| m.name), Html.on_input(|v, m| { ..m, name: v })], [])),
					field("Email", el("input", [attr("id", "email"), Html.prop_of("value", |m| m.email), Html.on_input(|v, m| { ..m, email: v })], [])),
					Html.show(|m| m.email != "" and !valid_email(m.email), el("label", [Html.class("error")], [text("Not an email")])),
					field(
						"Age",
						el(
							"div",
							[],
							[
								el(
									"input",
									[
										attr("id", "age"),
										attr("type", "range"),
										attr("min", "18"),
										attr("max", "99"),
										attr("step", "1"),
										Html.prop_of("value", |m| m.age.to_str()),
										Html.on_input(|v, m| { ..m, age: F64.from_str(v) ?? m.age }),
									],
									[],
								),
								text_of(|m| m.age.to_str()),
							],
						),
					),
					field(
						"Country",
						el(
							"select",
							[attr("id", "country"), Html.prop_of("value", |m| m.country), Html.on("change", |k, m| { ..m, country: k })],
							[option("ua", "Ukraine"), option("pt", "Portugal"), option("ge", "Georgia")],
						),
					),
					el(
						"label",
						[],
						[
							el("input", [attr("id", "agree"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.agree), Html.on("change", |v, m| { ..m, agree: v == "true" })], []),
							text("I agree"),
						],
					),
					el(
						"button",
						[
							attr("id", "submit"),
							Html.bool_of("disabled", |m| !valid(m)),
							Html.on_click_run(|m| { ..m, status: "sending" }, submit!),
						],
						[text("Sign up")],
					),
					text_of(|m| m.status),
				],
			),
		],
	)

option : Str, Str -> View(Model)
option = |value, caption| el("option", [attr("value", value)], [text(caption)])

field : Str, View(Model) -> View(Model)
field = |caption, input| el("div", [], [el("label", [], [text(caption)]), input])

valid_email : Str -> Bool
valid_email = |e| e.contains("@") and e.contains(".")

valid : Model -> Bool
valid = |m| m.name.trim() != "" and valid_email(m.email) and m.agree

submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	m = io.read!(|x| x)
	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\",\"country\":\"${m.country}\"}"
	status =
		match Http.post("${m.api}/signup").body(Codec.bytes("application/json"), body.to_utf8()).send!(io, Http.response) {
			Ok(resp) => "sent: ${resp.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "network error"
		}
	io.write!(|s| { ..s, status })
	Ok({})
}
