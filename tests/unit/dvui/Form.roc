import dvui.Dvui
import core.View
import core.Io
import core.Http
import core.Codec
import dvui.Style
import core.TestHost

Form :: [].{
	Model : { name : Str, email : Str, age : F64, country : Str, agree : Bool, status : Str }

	init : Form.Model
	init = { name: "", email: "", age: 30, country: "ua", agree: Bool.False, status: "" }

	view : View(Form.Model)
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
								Dvui.styled(primary),
								Dvui.disabled_of(|m| !valid(m)),
								Dvui.on_click_run(|m| { ..m, status: "sending" }, submit!),
							],
							[Dvui.text("Sign up")],
						),
						Dvui.text_of(|m| m.status),
					],
				),
			],
		)
}

field : Str, View(Form.Model) -> View(Form.Model)
field = |caption, input| Dvui.column([Dvui.gap(4)], [Dvui.label([Dvui.font_size(12), Dvui.weight(Bold)], [Dvui.text(caption)]), input])

valid_email : Str -> Bool
valid_email = |e| e.contains("@") and e.contains(".")

valid : Form.Model -> Bool
valid = |m| m.name.trim() != "" and valid_email(m.email) and m.agree

# The click writes "sending" and starts the post; its reply writes the status.
submit! : Io(Form.Model) => Try({}, [Canceled])
submit! = |io| {
	m = io.read!(|x| x)
	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\",\"country\":\"${m.country}\"}"
	status =
		match Http.post("https://example.com/signup").body(Codec.bytes("application/json"), body.to_utf8()).send!(io, Http.response) {
			Ok(resp) => "sent: ${resp.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "network error"
		}
	io.write!(|s| { ..s, status })
	Ok({})
}

primary : Style.Status -> Style
primary = |st| Style.new.radius(6).bg(if st.disabled Token(Control) else if st.pressed Token(PrimaryStrong) else if st.hovered Token(PrimaryWeak) else Token(Primary))

expect {
	h = TestHost.start(Form.view, Form.init)
		.fire_on("text_input#name", 0, "input", "Ann")
		.fire_on("text_input#email", 0, "input", "ann@x.org")
		.fire_on("slider#age", 0, "change", "42")
		.fire_on("select#country", 0, "change", "pt")
		.fire_on("checkbox#agree", 0, "change", "true")
	m = h.model()
	m.age == 42 and m.country == "pt" and valid(m) and h.lawful() and h.count("label.error") == 0
}

expect {
	h = TestHost.start(Form.view, Form.init).fire_on("text_input#email", 0, "input", "nope")
	h.count("label.error") == 1 and h.lawful()
}

# An input is a full write: the 9 holes of the form run. The desktop engine counts the
# same (`expect calls` in tests/dvui/scripts/signup.scm, phase 7).
expect TestHost.start(Form.view, Form.init).fire_on("text_input#name", 0, "input", "Ann").evals() == 9
