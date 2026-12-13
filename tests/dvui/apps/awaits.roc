app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.Ctx
import core.Io
import core.Http
import core.View

# Await blocks on the DVUI platform (docs/BOINK_TASK_WRITES.md 4.3, step AW2;
# tests/dvui/sched/awaits.scm): engine op 17 and `roc_settle` in the simulation host. The
# await of `#main` is keyed by `key`; its task of key "a" also starts an `io.run!` child.
# Its settled part reads `count` and holds a nested await. The await in the `show` is
# hidden while its task runs. The await in the second `show` is hidden while its task runs,
# and that task ends `Ok` though its wait answered `Canceled` (TC3). HTTP is the script's
# routes.
Model : { key : Str, shown : Bool, late : Bool, count : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { key: "a", shown: Bool.False, late: Bool.False, count: 0 }

Fail : Http.Error

main_task! : Str, Io({}) => Try(Str, Fail)
main_task! = |k, io| {
	if k == "a" {
		io.run!(
			|c| {
				_ = Http.get("http://a.test/child").send!(c, Http.as_text)?
				Ok({})
			},
		)
	}
	body = Http.get("http://a.test/k/${k}").send!(io, Http.as_text)?
	Ok("${k}:${body}")
}

get! : Str, Io({}) => Try(Str, Fail)
get! = |k, io| Http.get("http://a.test/${k}").send!(io, Http.as_text)

# Ignores the answer of its wait and ends `Ok`, also when it was canceled (TC3): the host
# drops the settle of a canceled task, whatever its result.
ignore! : Str, Io({}) => Try(Str, Fail)
ignore! = |k, io| {
	_ = Http.get("http://a.test/${k}").send!(io, Http.as_text)
	Ok(k)
}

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
					Dvui.button([Dvui.id("late-toggle"), Dvui.on_click(|m| { ..m, late: !m.late })], [Dvui.text("late")]),
					View.await(
						|m| m.key,
						main_task!,
						Dvui.label([Dvui.id("loading")], [Dvui.text("Loading "), Dvui.text_of(|m| m.key)]),
						main_part,
						|e| Dvui.label([Dvui.id("error")], [Dvui.text(Str.inspect(e))]),
					),
					Dvui.show(|m| m.shown, View.await(|_| "side", get!, Dvui.label([Dvui.id("side")], [Dvui.text("side...")]), |t| Dvui.label([Dvui.id("side")], [Dvui.text(t)]), |_| Dvui.text("side failed"))),
					Dvui.show(|m| m.late, View.await(|_| "late", ignore!, Dvui.label([Dvui.id("late")], [Dvui.text("late...")]), |t| Dvui.label([Dvui.id("late")], [Dvui.text(t)]), |_| Dvui.text("late failed"))),
				],
			),
		],
	)
