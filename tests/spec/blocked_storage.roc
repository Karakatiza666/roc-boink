app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.View
import core.Ctx
import core.Io
import core.Lens
import core.Stored
import core.Codec

# The app of tests/spec/specs/blocked_storage*.scm: every storage operation of both areas in a
# task, and `View.persist` (the `storage` subscription) of a key of each area.
Model : { session : Str, local : Str, a : Str, b : Str, note_a : Str, note_b : Str }

main = App.{ init!, view }

a_key : Stored(Str)
a_key = Stored.local("a", Codec.text)

b_key : Stored(Str)
b_key = Stored.session("b", Codec.text)

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { session: "", local: "", a: "-", b: "-", note_a: "", note_b: "" }

a_lens : Lens(Model, Str)
a_lens = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })

b_lens : Lens(Model, Str)
b_lens = Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) })

word : Stored.Problem -> Str
word = |p|
	match p {
		Removed => "removed"
		Missing => "missing"
		Invalid(_) => "invalid"
		Quota => "quota"
		Unencodable(_) => "unencodable"
		Failed(_) => "failed"
	}

# One word for each answer: `ok`, `missing`, `quota`, `failed` or `canceled`.
loaded : Try(Str, [Canceled, Missing, Invalid(Str), Failed(Str)]) -> Str
loaded = |r|
	match r {
		Ok(_) => "ok"
		Err(Missing) => "missing"
		Err(Invalid(_)) => "invalid"
		Err(Failed(_)) => "failed"
		Err(Canceled) => "canceled"
	}

stored : Try({}, [Canceled, Quota, Unencodable(Str), Failed(Str)]) -> Str
stored = |r|
	match r {
		Ok({}) => "ok"
		Err(Quota) => "quota"
		Err(Unencodable(_)) => "unencodable"
		Err(Failed(_)) => "failed"
		Err(Canceled) => "canceled"
	}

done : Try(_, [Canceled, Failed(Str)]) -> Str
done = |r|
	match r {
		Ok(_) => "ok"
		Err(Failed(_)) => "failed"
		Err(Canceled) => "canceled"
	}

all! : Stored(Str), Stored.Area, Io(Model) => Str
all! = |key, area, io| {
	load = loaded(io.load!(key))
	store = stored(io.store!(key, "x"))
	forget = done(io.forget!(key))
	keys = done(io.stored_keys!(area))
	clear = done(io.clear_stored!(area))
	"load ${load}, store ${store}, forget ${forget}, keys ${keys}, clear ${clear}"
}

line : Str, (Model -> Str) -> View(Model)
line = |id, f| el("p", [attr("id", id)], [text_of(f)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			View.persist(a_key, a_lens, |p, m| { ..m, note_a: word(p) }),
			View.persist(b_key, b_lens, |p, m| { ..m, note_b: word(p) }),
			line("session", |m| "session: ${m.session}"),
			line("local", |m| "local: ${m.local}"),
			line("a", |m| "a: ${m.a} ${m.note_a}"),
			line("b", |m| "b: ${m.b} ${m.note_b}"),
			el(
				"button",
				[
					on_click_with(
						|m, ctx| {
							ctx.run!(
								|io| {
									s = all!(b_key, Session, io)
									l = all!(a_key, Local, io)
									durable = done(io.durable_storage!())
									io.write!(|m2| { ..m2, session: s, local: "${l}, durable ${durable}" })
									Ok({})
								},
							)
							m
						},
					),
				],
				[text("Run")],
			),
			el(
				"button",
				[
					on_click_with(
						|m, ctx| {
							ctx.run!(
								|io| {
									r = stored(io.store!(Stored.local("big", Codec.text), "x".repeat(20000000)))
									io.write!(|m2| { ..m2, local: "store ${r}" })
									Ok({})
								},
							)
							m
						},
					),
				],
				[text("Fill")],
			),
		],
	)
