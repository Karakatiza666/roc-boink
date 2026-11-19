app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import dvui.Dvui
import core.View
import core.Ctx

# A sign-up form: text inputs, a slider, a select, a checkbox, a button
# disabled until the form is valid, and a handler that posts with
# `ctx.post!` (on this platform the reply effect runs as a task).
Model : { api : Str, name : Str, email : Str, age : F64, country : Str, agree : Bool, status : Str }

## The first argument is the API base URL (tests point it at a local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { api: arg_or(args, "https://api.example.com"), name: "", email: "", age: 30, country: "ua", agree: Bool.False, status: "" }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Sign up"), Dvui.size(420, 520)],
		[
			Dvui.column(
				[Dvui.pad(24), Dvui.gap(12), Dvui.width(Px(360))],
				[
					field("Name", Dvui.text_input([Dvui.id("name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v })])),
					field("Email", Dvui.text_input([Dvui.id("email"), Dvui.value_of(|m| m.email), Dvui.on_input(|v, m| { ..m, email: v })])),
					Dvui.show(|m| m.email != "" and !valid_email(m.email), Dvui.label([Dvui.class("error"), Dvui.fg(Rgb(200, 30, 30))], [Dvui.text("Not an email")])),
					field(
						"Age",
						Dvui.row(
							[Dvui.gap(8), Dvui.align(Center)],
							[
								Dvui.slider(18, 99, [Dvui.id("age"), Dvui.width(Fill), Dvui.number_of(|m| m.age), Dvui.on_slide(|v, m| { ..m, age: v })]),
								Dvui.text_of(|m| m.age.to_str()),
							],
						),
					),
					field(
						"Country",
						Dvui.select(
							[Dvui.id("country"), Dvui.selected_of(|m| m.country), Dvui.on_pick(|k, m| { ..m, country: k })],
							[Dvui.option("ua", "Ukraine"), Dvui.option("pt", "Portugal"), Dvui.option("ge", "Georgia")],
						),
					),
					Dvui.checkbox([Dvui.id("agree"), Dvui.checked_of(|m| m.agree), Dvui.on_toggle(|b, m| { ..m, agree: b })], [Dvui.text("I agree")]),
					Dvui.button(
						[
							Dvui.id("submit"),
							Dvui.bg(Token("primary")),
							Dvui.radius(6),
							Dvui.pressed(Dvui.bg(Token("primary_dark"))),
							Dvui.disabled_of(|m| !valid(m)),
							Dvui.on_click_with(submit!),
						],
						[Dvui.text("Sign up")],
					),
					Dvui.text_of(|m| m.status),
				],
			),
		],
	)

field : Str, View(Model) -> View(Model)
field = |caption, input| Dvui.column([Dvui.gap(4)], [Dvui.label([Dvui.font_size(12), Dvui.weight(Bold)], [Dvui.text(caption)]), input])

valid_email : Str -> Bool
valid_email = |e| e.contains("@") and e.contains(".")

valid : Model -> Bool
valid = |m| m.name.trim() != "" and valid_email(m.email) and m.agree

# The request goes out; its reply writes the status later.
submit! : Model, Ctx(Model) => Model
submit! = |m, ctx| {
	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\",\"country\":\"${m.country}\"}"
	ctx.post!(
		"${m.api}/signup",
		body.to_utf8(),
		|r|
			|s|
				match r {
					Ok(resp) => { ..s, status: "sent: ${resp.status.to_str()}" }
					Err(_) => { ..s, status: "network error" }
				},
	)
	{ ..m, status: "sending" }
}
