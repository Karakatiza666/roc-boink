app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.Ctx
import core.Io
import core.Lens
import core.View

# The app of the `expect-react` specs (docs/BOINK_SPECS.md 17, RT1b): tests/spec/specs/react.scm
# (every runner but macOS) and react_tasks.scm (the engine runners). "+" counts up (one
# hole); "add" appends an item to a keyed list (its keys hole, a new item block); "ask"
# changes the key of an await whose task answers at once (an await start and a settle in the
# step); "stop" hides a task node that sleeps for a minute (a task started at the mount,
# canceled by the click). tests/dvui/apps/spec_react.roc is the same app in the DVUI
# vocabulary.
Model : { count : U64, items : List(Str), next : U64, q : Str, on : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0, items: ["a", "b"], next: 0, q: "x", on: Bool.True }

# The await's task: its key back, with no wait.
echo! : Str, Io({}) => Try(Str, [Canceled])
echo! = |k, _io| Ok(k)

items : Lens(Model, List(Str))
items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "plus"), on_click(|m| { ..m, count: m.count + 1 })], [text("+")]),
			el("span", [attr("id", "count")], [text_of(|m| "count ${m.count.to_str()}")]),
			el("button", [attr("id", "add"), on_click(|m| { ..m, items: m.items.append("n${m.next.to_str()}"), next: m.next + 1 })], [text("add")]),
			el("ul", [], [Html.each(items, |s| s, el("li", [], [text_of(|s| s)]))]),
			el("button", [attr("id", "ask"), on_click(|m| { ..m, q: "${m.q}y" })], [text("ask")]),
			el("p", [attr("id", "answer")], [Html.await(|m| m.q, echo!, text("..."), |a| el("b", [], [text(a)]), |_| text("failed"))]),
			el("button", [attr("id", "stop"), on_click(|m| { ..m, on: !m.on })], [text("stop")]),
			Html.show(|m| m.on, el("i", [attr("id", "ticker")], [text("tick"), Html.task("tick", |io| io.sleep!(60000))])),
		],
	)
