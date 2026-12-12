app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click, text, text_of, window]
import core.View
import core.Ctx
import core.Lens
import core.Stored
import core.Codec

# tests/spec/persist.roc in the DVUI vocabulary (ST8): `View.persist` keeps three fields of the
# model in storage, the same ids and texts.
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

action : Str, (Model -> Model) -> View(Model)
action = |name, f| button([on_click(f)], [text(name)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| label([Dvui.id(id)], [text_of(f)])

view : View(Model)
view =
	window(
		[Dvui.title("Persist")],
		[
			column(
				[],
				[
					View.persist(theme_key, theme_lens, problem),
					View.persist(n_key, n_lens, problem),
					View.persist(bad_key, bad_lens, problem),
					line("theme", |m| "theme: ${m.theme}"),
					line("n", |m| "n: ${m.n.to_str()}"),
					line("bad", |m| "bad: ${m.bad.to_str()}"),
					line("note", |m| "note: ${m.note}"),
					action("Light", |m| { ..m, theme: "light" }),
					action("Inc", |m| { ..m, n: m.n + 1 }),
					action("Click", |m| { ..m, clicks: m.clicks + 1 }),
				],
			),
		],
	)
