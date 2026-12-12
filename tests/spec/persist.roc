app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx
import core.Lens
import core.Stored
import core.Codec

# The app of tests/spec/specs/persist.scm (ST8): `View.persist` keeps three fields of the model
# in storage, a text key (`theme`), a `Codec.msgpack` key (`n`, kinds 74 and 75: base64 text in the
# local area) and a `Codec.msgpack` key the setup seeds with bytes that do not decode (`bad`).
# Nothing reads storage in `init!`: the node reads at mount, stores after a change, takes
# another tab's change (the spec step `storage-changed`) and reports a problem into `note`.
Model : { theme : Str, n : U64, bad : U64, note : Str, clicks : U64 }

main = App.{ init!, view }

theme_key : Stored(Str)
theme_key = Stored.local("theme", Codec.text)

n_key : Stored(U64)
n_key = Stored.local("n", Codec.msgpack({}))

bad_key : Stored(U64)
bad_key = Stored.local("bad", Codec.msgpack({}))

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { theme: "light", n: 0, bad: 3, note: "", clicks: 0 }

theme_lens : Lens(Model, Str)
theme_lens = Lens.new(|m| m.theme, |m, f| { ..m, theme: f(m.theme) })

n_lens : Lens(Model, U64)
n_lens = Lens.new(|m| m.n, |m, f| { ..m, n: f(m.n) })

bad_lens : Lens(Model, U64)
bad_lens = Lens.new(|m| m.bad, |m, f| { ..m, bad: f(m.bad) })

# One short word for each problem, so the spec does not repeat a codec's message.
problem : Stored.Problem, Model -> Model
problem = |p, m| {
	word =
		match p {
			Removed => "removed"
			Missing => "missing"
			Invalid(_) => "invalid"
			Quota => "quota"
			Unencodable(_) => "unencodable"
			Failed(_) => "failed"
		}
	{ ..m, note: word }
}

button : Str, (Model -> Model) -> View(Model)
button = |label, f| el("button", [on_click(f)], [text(label)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| el("p", [attr("id", id)], [text_of(f)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			View.persist(theme_key, theme_lens, problem),
			View.persist(n_key, n_lens, problem),
			View.persist(bad_key, bad_lens, problem),
			line("theme", |m| "theme: ${m.theme}"),
			line("n", |m| "n: ${m.n.to_str()}"),
			line("bad", |m| "bad: ${m.bad.to_str()}"),
			line("note", |m| "note: ${m.note}"),
			button("Light", |m| { ..m, theme: "light" }),
			button("Inc", |m| { ..m, n: m.n + 1 }),
			button("Click", |m| { ..m, clicks: m.clicks + 1 }),
		],
	)
