app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Style
import dvui.Theme
import pf.Args
import core.View
import core.Ctx
import core.Io
import core.Http
import core.Codec

# A sign-up form: text inputs, a slider, a select, a checkbox, a button
# disabled until the form is valid and styled per status from theme roles,
# and a click that writes "sending" and starts the post (`on_click_run`).
Model : { api : Str, name : Str, email : Str, age : F64, country : Str, agree : Bool, status : Str }

main = App.{ init!, view }

## The first argument is the API base URL (tests point it at a local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { api: Args.first_or(args, "https://api.example.com"), name: "", email: "", age: 30, country: "ua", agree: False, status: "" }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Sign up"), Dvui.size(420, 520), Dvui.theme(Theme.light)],
		[
			Dvui.column(
				[Dvui.pad(24).gap(12).width(Px(360))],
				# Labels: each field reads and writes its own part of the model, so an edit
				# refreshes that field and the parts that read it (the button), not the form.
				[
					field("Name", Dvui.scope("name", Dvui.text_input([Dvui.id("name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v })]))),
					field("Email", Dvui.scope("email", Dvui.text_input([Dvui.id("email"), Dvui.value_of(|m| m.email), Dvui.on_input(|v, m| { ..m, email: v })]))),
					Dvui.scope("email", Dvui.show(|m| m.email != "" and !valid_email(m.email), Dvui.label([Dvui.class("error"), Dvui.fg(Rgb(200, 30, 30))], [Dvui.text("Not an email")]))),
					field(
						"Age",
						Dvui.scope(
							"age",
							Dvui.row(
								[Dvui.gap(8), Dvui.align(Center)],
								[
									Dvui.slider(18, 99, [Dvui.id("age"), Dvui.width(Px(200)), Dvui.step(1), Dvui.number_of(|m| m.age), Dvui.on_slide(|v, m| { ..m, age: v })]),
									Dvui.text_of(|m| m.age.to_str()),
								],
							),
						),
					),
					field(
						"Country",
						Dvui.scope(
							"country",
							Dvui.select(
								[Dvui.id("country"), Dvui.selected_of(|m| m.country), Dvui.on_pick(|k, m| { ..m, country: k })],
								[Dvui.option("ua", "Ukraine"), Dvui.option("pt", "Portugal"), Dvui.option("ge", "Georgia")],
							),
						),
					),
					Dvui.scope("agree", Dvui.checkbox([Dvui.id("agree"), Dvui.checked_of(|m| m.agree), Dvui.on_toggle(|b, m| { ..m, agree: b })], [Dvui.text("I agree")])),
					# The button reads the fields `valid` reads; its click and its task write `status`.
					Dvui.scope(
						"name email agree status",
						Dvui.button(
							[
								Dvui.id("submit"),
								Dvui.styled(primary),
								Dvui.disabled_of(|m| !valid(m)),
								Dvui.on_click_run(|m| { ..m, status: "sending" }, submit!).writes("status"),
							],
							[Dvui.text("Sign up")],
						),
					),
					Dvui.scope("status", Dvui.text_of(|m| m.status)),
				],
			),
		],
	)

## A themed primary button: base, hover, press and disabled from one function.
primary : Style.Status -> Style
primary = |st|
	Style.new
		.radius(6)
		.fg(if (st.disabled) Token(TextMuted) else Token(PrimaryText))
		.bg(
			if (st.disabled)
				Token(Control)
			else if (st.pressed)
				Token(PrimaryStrong)
			else if (st.hovered)
				Token(PrimaryWeak)
			else
				Token(Primary),
		)

field : Str, View(Model) -> View(Model)
field = |caption, input| Dvui.column([Dvui.gap(4)], [Dvui.label([Dvui.font_size(12), Dvui.weight(Bold)], [Dvui.text(caption)]), input])

valid_email : Str -> Bool
valid_email = |e| e.contains("@") and e.contains(".")

valid : Model -> Bool
valid = |m| m.name.trim() != "" and valid_email(m.email) and m.agree

# The request goes out; its reply writes the status. The task belongs to the
# button's block and sees the "sending" write.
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
