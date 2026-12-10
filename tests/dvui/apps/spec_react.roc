app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click, text, text_of, window]
import core.Ctx
import core.Io
import core.Lens
import core.View

# tests/spec/react.roc in the DVUI vocabulary (docs/BOINK_SPECS.md 17, RT1b): "+" counts up,
# "add" appends an item to a keyed list, "ask" changes the key of an await whose task
# answers at once, "stop" hides a task node that sleeps for a minute.
Model : { count : U64, items : List(Str), next : U64, q : Str, on : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, items: ["a", "b"], next: 0, q: "x", on: Bool.True }

echo! : Str, Io({}) => Try(Str, [Canceled])
echo! = |k, _io| Ok(k)

items : Lens(Model, List(Str))
items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

view : View(Model)
view =
	window(
		[Dvui.title("React")],
		[
			column(
				[],
				[
					button([Dvui.id("plus"), on_click(|m| { ..m, count: m.count + 1 })], [text("+")]),
					label([Dvui.id("count")], [text_of(|m| "count ${m.count.to_str()}")]),
					button([Dvui.id("add"), on_click(|m| { ..m, items: m.items.append("n${m.next.to_str()}"), next: m.next + 1 })], [text("add")]),
					column([], [Dvui.each(items, |s| s, label([], [text_of(|s| s)]))]),
					button([Dvui.id("ask"), on_click(|m| { ..m, q: "${m.q}y" })], [text("ask")]),
					column([Dvui.id("answer")], [View.await(|m| m.q, echo!, text("..."), |a| label([], [text(a)]), |_| text("failed"))]),
					button([Dvui.id("stop"), on_click(|m| { ..m, on: !m.on })], [text("stop")]),
					Dvui.show(|m| m.on, column([Dvui.id("ticker")], [text("tick"), Dvui.task("tick", |io| io.sleep!(60000))])),
				],
			),
		],
	)
