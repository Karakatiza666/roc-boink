app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Codec
import core.Ctx
import core.Lens
import core.View
import html.Html exposing [attr, class, el, text, text_of]
import pf.Args
import core.TestHost

# examples/dvui/checks_l3/checks.roc with an html view (tests/dvui/sched/checks.scm); the task
# logic is the DVUI example's, unchanged. View: on_focus -> on("focus") ("true"/"false").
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
	el(
		"div",
		[class("field")],
		[
			el(
				"input",
				[
					Html.prop_of("value", |f| f.value),
					Html.on_input(|t, f| { ..f, value: t, check: Unchecked }),
					# Check when the field loses focus.
					Html.on("focus", |focused, f| if (focused == "true") f else ask(f)),
				],
				[],
			),
			text_of(
				|f|
					match f.check {
						Unchecked => ""
						Checking => "checking..."
						Valid => "ok"
						Invalid(why) => why
					},
			),
			Html.show(|f| f.check == Checking, Html.effect(|f| f.value, check!)),
		],
	)

fields_lens : Lens(Model, List(Field))
fields_lens = Lens.new(|m| m.fields, |m, f| { ..m, fields: f(m.fields) })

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
					Html.each(fields_lens, |f| f.name, field_view),
					el("button", [Html.on_click_with(on_submit!)], [text("Submit")]),
					text_of(|m| Str.inspect(m.submit)),
				],
			),
		],
	)

# A field is checked while it is `Checking`, by a task keyed by its value:
# typing makes it `Unchecked` (the check ends), blur asks again (a new key).
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("div.field input", 1, "input", "a@b.c").fire_on("div.field input", 1, "focus", "false")
	h2 = h1.fire_on("div.field input", 1, "input", "a@b.cd")
	h3 = h2.fire_on("div.field input", 1, "focus", "false")
	h0.tasks() == [] and h1.tasks() == [" a@b.c"] and h2.tasks() == [] and h3.tasks() == [" a@b.cd"] and h3.lawful()
}
