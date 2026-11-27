app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import dvui.Dvui
import core.Ctx
import core.Io
import core.View

# Await blocks on the DVUI platform (docs/BOINK_TASK_WRITES.md 4.3, step AW2;
# tests/dvui/sched/awaits.txt): engine op 17 and `roc_settle` in the simulation host. The
# await of `#main` is keyed by `key`; its task of key "a" also starts an `io.run!` child.
# Its settled part reads `count` and holds a nested await. The await in the `show` is
# hidden while its task runs. HTTP is the script's routes.
Model : { key : Str, shown : Bool, count : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { key: "a", shown: Bool.False, count: 0 }

Fail : [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8]

main_task! : Str, Io({}) => Try(Str, Fail)
main_task! = |k, io| {
	if k == "a" {
		io.run!(
			|c| {
				_ = c.get_text!("http://a.test/child")?
				Ok({})
			},
		)
	}
	body = io.get_text!("http://a.test/k/${k}")?
	Ok("${k}:${body}")
}

get! : Str, Io({}) => Try(Str, Fail)
get! = |k, io| io.get_text!("http://a.test/${k}")

main_part : Str -> View(Model)
main_part = |v|
	Dvui.column(
		[],
		[
			Dvui.label([Dvui.id("got")], [Dvui.text(v), Dvui.text_of(|m| " n=${m.count.to_str()}")]),
			View.await(|_| "nested", get!, Dvui.label([Dvui.id("nested")], [Dvui.text("nested...")]), |n| Dvui.label([Dvui.id("nested")], [Dvui.text(n)]), |_| Dvui.text("nested failed")),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("awaits")],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					Dvui.button([Dvui.id("b"), Dvui.on_click(|m| { ..m, key: "b" })], [Dvui.text("b")]),
					Dvui.button([Dvui.id("c"), Dvui.on_click(|m| { ..m, key: "c" })], [Dvui.text("c")]),
					Dvui.button([Dvui.id("toggle"), Dvui.on_click(|m| { ..m, shown: !m.shown })], [Dvui.text("toggle")]),
					Dvui.button([Dvui.id("inc"), Dvui.on_click(|m| { ..m, count: m.count + 1 })], [Dvui.text("inc")]),
					View.await(
						|m| m.key,
						main_task!,
						Dvui.label([Dvui.id("loading")], [Dvui.text("Loading "), Dvui.text_of(|m| m.key)]),
						main_part,
						|e| Dvui.label([Dvui.id("error")], [Dvui.text(Str.inspect(e))]),
					),
					Dvui.show(|m| m.shown, View.await(|_| "side", get!, Dvui.label([Dvui.id("side")], [Dvui.text("side...")]), |t| Dvui.label([Dvui.id("side")], [Dvui.text(t)]), |_| Dvui.text("side failed"))),
				],
			),
		],
	)
