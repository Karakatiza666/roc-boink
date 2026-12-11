app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click]
import core.Ctx
import core.Io
import core.Lens
import core.View

# Await blocks on the engine (docs/BOINK_TASK_WRITES.md 4.3, step AW2): the op 17 slot and
# the host's settle. tests/e2e/settles_test.roc drives it.
# - `#main`, keyed by `key`: a task of key "a" or "b" takes 2 s, any other key 0.3 s; the
#   task of key "a" also starts an `io.run!` child that takes 5 s. Its settled part reads
#   `count` and holds a nested await (a task of 1 s).
# - `#side`, in a `show`: a task of 1.5 s, which the test hides before it ends.
# - `#lang`, in `Html.focus` on `prefs` (keyed by `lang`), and one await in each item of
#   `items`: tasks of 0.1 s. The settled part of `#lang` has no handler, so a settle with
#   the same text (a new key back to "en") uses the part compiled before (AW2c).
Model : { key : Str, shown : Bool, count : U64, prefs : { lang : Str }, items : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { key: "a", shown: Bool.False, count: 0, prefs: { lang: "en" }, items: ["x", "y"] }

# The task of `#main`: the key it started with, and the answer of the dev server.
main_task! : Str, Io({}) => Try(Str, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
main_task! = |k, io| {
	if k == "a" {
		io.run!(
			|c| {
				_ = c.get_text!("/after/5000")?
				Ok({})
			},
		)
	}
	ms = if k == "a" or k == "b" "2000" else "300"
	body = io.get_text!("/after/${ms}")?
	Ok("${k}:${body}")
}

fast! : Str, Io({}) => Try(Str, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
fast! = |k, io| {
	_ = io.get_text!("/after/100")?
	Ok(k)
}

slow! : Str, Io({}) => Try(Str, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
slow! = |k, io| {
	_ = io.get_text!("/after/1000")?
	Ok(k)
}

# The settled part of `#main`: one hole (it reads `count`) and a nested await.
main_part : Str -> View(Model)
main_part = |v|
	el(
		"div",
		[],
		[
			el("p", [attr("id", "got")], [text(v), text_of(|m| " n=${m.count.to_str()}")]),
			Html.await(|_| "n", |k, io| slow!(k, io), el("i", [], [text("nested...")]), |n| el("b", [attr("id", "nested")], [text("nested ${n}")]), |_| text("nested failed")),
		],
	)

lang_view : View({ lang : Str })
lang_view = Html.await(|p| p.lang, fast!, el("i", [], [text("...")]), |l| el("b", [attr("id", "lang")], [text(l), text_of(|p| " [${p.lang}]")]), |_| text("lang failed"))

item_view : View(Str)
item_view = el("li", [], [Html.await(|s| s, fast!, text("item..."), |s| el("span", [attr("class", "item")], [text("item ${s}")]), |_| text("item failed"))])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "b"), on_click(|m| { ..m, key: "b" })], [text("b")]),
			el("button", [attr("id", "c"), on_click(|m| { ..m, key: "c" })], [text("c")]),
			el("button", [attr("id", "toggle"), on_click(|m| { ..m, shown: !m.shown })], [text("toggle")]),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text("inc")]),
			el("button", [attr("id", "fr"), on_click(|m| { ..m, prefs: { lang: "fr" } })], [text("fr")]),
			el("button", [attr("id", "en"), on_click(|m| { ..m, prefs: { lang: "en" } })], [text("en")]),
			el("section", [attr("id", "main")], [Html.await(|m| m.key, main_task!, el("p", [attr("id", "loading")], [text("Loading "), text_of(|m| m.key)]), main_part, |e| el("p", [attr("id", "error")], [text(Str.inspect(e))]))]),
			Html.show(|m| m.shown, el("section", [attr("id", "side")], [Html.await(|_| "s", |_, io| io.get_text!("/after/1500"), text("side..."), |t| el("b", [attr("id", "side-got")], [text(t)]), |_| text("side failed"))])),
			Html.focus(Lens.new(|m| m.prefs, |m, f| { ..m, prefs: f(m.prefs) }), lang_view),
			el("ul", [], [Html.each(Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) }), |s| s, item_view)]),
		],
	)
