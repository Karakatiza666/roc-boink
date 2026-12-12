app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click_with, text, text_of, window]
import core.View
import core.Ctx
import core.Stored
import core.Codec

# tests/spec/stored_msgpack.roc in the DVUI vocabulary (ST5): a `Stored` with `Codec.msgpack`
# (kinds 74 and 75), the same ids and texts.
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

action : Str, (Model, Ctx(Model) => Model) -> View(Model)
action = |name, h!| button([on_click_with(h!)], [text(name)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| label([Dvui.id(id)], [text_of(f)])

view : View(Model)
view =
	window(
		[Dvui.title("Stored bytes")],
		[
			column(
				[],
				[
					line("n", |m| "n: ${m.n.to_str()}"),
					line("state", |m| m.state),
					line("bad", |m| "bad: ${m.bad}"),
					line("none", |m| "none: ${m.none}"),
					line("keys", |m| m.keys),
					line("durable", |m| m.durable),
					action(
						"Add",
						|m, ctx| {
							ctx.store!(count, m.n + 1, |r| |m2| { ..m2, state: kept(r) })
							{ ..m, n: m.n + 1 }
						},
					),
					action(
						"Tab",
						|m, ctx| {
							ctx.store!(tab, 9, |_| |m2| m2)
							m
						},
					),
					action(
						"Keys",
						|m, ctx| {
							ctx.stored_keys!(Local, |r| |m2| { ..m2, keys: Str.join_with(r ?? [], ",") })
							m
						},
					),
					action(
						"Clear tab",
						|m, ctx| {
							ctx.clear_stored!(Session, |_| |m2| m2)
							m
						},
					),
					action(
						"Forget",
						|m, ctx| {
							ctx.forget!(count, |_| |m2| m2)
							m
						},
					),
					action(
						"Clear",
						|m, ctx| {
							ctx.clear_stored!(Local, |_| |m2| m2)
							m
						},
					),
					action(
						"Durable",
						|m, ctx| {
							ctx.durable_storage!(|r| |m2| { ..m2, durable: if ((r ?? Bool.False) == Bool.True) "durable" else "not durable" })
							m
						},
					),
				],
			),
		],
	)
