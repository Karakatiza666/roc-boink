app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.View
import core.Ctx
import core.Stored
import core.Codec

# The app of tests/spec/specs/stored_msgpack.scm (ST5): a `Stored` with `Codec.msgpack`, so the host
# keeps the bytes (kinds 74 and 75: base64 text in the local area). `init!` reads the count,
# a key whose text is not base64 and a key that is not there; "Add" stores count + 1 and
# shows the reply (it comes after the host has written); "Tab" stores a session key; "Keys"
# lists the local keys; "Clear tab", "Forget" and "Clear" remove a session area, the count
# and the local area; "Durable" asks the host to keep the storage.
Model : { n : U64, state : Str, bad : Str, none : Str, keys : Str, durable : Str }

main = App.{ init!, view }

count : Stored(U64)
count = Stored.local("count", Codec.msgpack({}))

bad : Stored(U64)
bad = Stored.local("bad", Codec.msgpack({}))

none : Stored(U64)
none = Stored.local("none", Codec.msgpack({}))

tab : Stored(U64)
tab = Stored.session("tab", Codec.msgpack({}))

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.load!(count, |r| |m| { ..m, n: r ?? 0 })
	ctx.load!(bad, |r| |m| { ..m, bad: problem(r) })
	ctx.load!(none, |r| |m| { ..m, none: problem(r) })
	{ n: 0, state: "", bad: "", none: "", keys: "", durable: "" }
}

problem : Try(U64, Stored.ReadErr) -> Str
problem = |r|
	match r {
		Ok(n) => "read ${n.to_str()}"
		Err(Missing) => "missing"
		Err(Invalid(_)) => "invalid"
		Err(Failed(why)) => "failed ${why}"
	}

kept : Try({}, Stored.WriteErr) -> Str
kept = |r|
	match r {
		Ok({}) => "kept"
		Err(Quota) => "quota"
		Err(Unencodable(_)) => "unencodable"
		Err(Failed(why)) => "failed ${why}"
	}

button : Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |label, h!| el("button", [on_click_with(h!)], [text(label)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| el("p", [attr("id", id)], [text_of(f)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			line("n", |m| "n: ${m.n.to_str()}"),
			line("state", |m| m.state),
			line("bad", |m| "bad: ${m.bad}"),
			line("none", |m| "none: ${m.none}"),
			line("keys", |m| m.keys),
			line("durable", |m| m.durable),
			button(
				"Add",
				|m, ctx| {
					ctx.store!(count, m.n + 1, |r| |m2| { ..m2, state: kept(r) })
					{ ..m, n: m.n + 1 }
				},
			),
			button(
				"Tab",
				|m, ctx| {
					ctx.store!(tab, 9, |_| |m2| m2)
					m
				},
			),
			button(
				"Keys",
				|m, ctx| {
					ctx.stored_keys!(Local, |r| |m2| { ..m2, keys: Str.join_with(r ?? [], ",") })
					m
				},
			),
			button(
				"Clear tab",
				|m, ctx| {
					ctx.clear_stored!(Session, |_| |m2| m2)
					m
				},
			),
			button(
				"Forget",
				|m, ctx| {
					ctx.forget!(count, |_| |m2| m2)
					m
				},
			),
			button(
				"Clear",
				|m, ctx| {
					ctx.clear_stored!(Local, |_| |m2| m2)
					m
				},
			),
			button(
				"Durable",
				|m, ctx| {
					ctx.durable_storage!(|r| |m2| { ..m2, durable: if ((r ?? Bool.False) == Bool.True) "durable" else "not durable" })
					m
				},
			),
		],
	)
