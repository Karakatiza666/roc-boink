app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Codec
import core.Ctx
import core.Lens
import core.View
import dvui.Dvui
import pf.Args
import core.TestHost

# A sign-up form with server checks. A field is checked while its state is
# `Checking`, by a task keyed by its value: typing (a new value, state
# `Unchecked`) cancels a stale check by data, with no key. Blur and submit only
# write `Checking`; submit then waits with `when!` until no field is checking.
Check : [Unchecked, Checking, Valid, Invalid(Str)]

## `url`: where this field's value is checked.
Field : { name : Str, url : Str, value : Str, check : Check }

Model : { api : Str, fields : List(Field), submit : [Idle, Waiting, Posting, Sent, Error(Str)] }

main = App.{ init!, view }

## The first argument is the API base URL (tests point it at a local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://api.example.com"))

init : Str -> Model
init = |api| {
	api,
	fields: ["username", "email", "invite"].map(|name| { name, url: "${api}/validate/${name}", value: "", check: Unchecked }),
	submit: Idle,
}

## Ask for a check: an empty field is invalid at once.
ask : Field -> Field
ask = |f|
	if f.check != Unchecked {
		f
	} else if f.value.trim() == "" {
		{ ..f, check: Invalid("required") }
	} else {
		{ ..f, check: Checking }
	}

## The check of one field, as a row task: its `Io` is the field.
check! : Str, Io(Field) => Try({}, [Canceled])
check! = |value, io| {
	url = io.read!(|f| f.url)
	verdict =
		match Http.get("${url}?v=${value}").send!(io, Http.as_text) {
			Ok("ok") => Valid
			Ok(why) => Invalid(why)
			Err(Canceled) => return Err(Canceled)
			Err(e) => Invalid("could not check: ${Str.inspect(e)}")
		}
	io.write!(|f| { ..f, check: verdict })
	Ok({})
}

submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	io.defer!(|m| if (m.submit == Waiting or m.submit == Posting) { ..m, submit: Idle } else m)
	fields = io.when!(|m| if (m.fields.any(|f| f.check == Checking)) Err(Pending) else Ok(m.fields))?
	if fields.all(|f| f.check == Valid) {
		io.write!(|m| { ..m, submit: Posting })
		api = io.read!(|m| m.api)
		body = Str.join_with(fields.map(|f| "${f.name}=${f.value}"), "&")
		next =
			match Http.post("${api}/signup").body(Codec.bytes("application/x-www-form-urlencoded"), body.to_utf8()).send!(io, Http.response) {
				Ok(r) if r.status < 300 => Sent
				Ok(r) => Error("HTTP ${r.status.to_str()}")
				Err(Canceled) => return Err(Canceled)
				Err(e) => Error(Str.inspect(e))
			}
		io.write!(|m| { ..m, submit: next })
	}
	Ok({})
}

on_submit! : Model, Ctx(Model) => Model
on_submit! = |m, ctx|
	match m.submit {
		Waiting | Posting => m
		_ => {
			ctx.run!(submit!)
			{ ..m, submit: Waiting, fields: m.fields.map(ask) }
		}
	}

field_view : View(Field)
field_view =
	Dvui.row(
		[Dvui.class("field"), Dvui.gap(8)],
		[
			Dvui.text_input([
				Dvui.value_of(|f| f.value),
				Dvui.on_input(|t, f| { ..f, value: t, check: Unchecked }),
				# Check when the field loses focus.
				Dvui.on_focus(|focused, f| if (focused) f else ask(f)),
			]),
			Dvui.text_of(
				|f|
					match f.check {
						Unchecked => ""
						Checking => "checking..."
						Valid => "ok"
						Invalid(why) => why
					},
			),
			Dvui.show(|f| f.check == Checking, Dvui.effect(|f| f.value, check!)),
		],
	)

fields_lens : Lens(Model, List(Field))
fields_lens = Lens.new(|m| m.fields, |m, f| { ..m, fields: f(m.fields) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Sign up"), Dvui.size(420, 360)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Labels: each part names the fields it reads and writes. A row's handlers
					# and its check task write the scope of the list.
					Dvui.scope("fields", Dvui.each(fields_lens, |f| f.name, field_view)),
					Dvui.scope("fields submit", Dvui.button([Dvui.on_click_with(on_submit!)], [Dvui.text("Submit")])),
					Dvui.scope("submit", Dvui.text_of(|m| Str.inspect(m.submit))),
				],
			),
		],
	)

# A field is checked while it is `Checking`, by a task keyed by its value:
# typing makes it `Unchecked` (the check ends), blur asks again (a new key).
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("row.field text_input", 1, "input", "a@b.c").fire_on("row.field text_input", 1, "focus", "false")
	h2 = h1.fire_on("row.field text_input", 1, "input", "a@b.cd")
	h3 = h2.fire_on("row.field text_input", 1, "focus", "false")
	h0.tasks() == [] and h1.tasks() == [" a@b.c"] and h2.tasks() == [] and h3.tasks() == [" a@b.cd"] and h3.lawful()
}
