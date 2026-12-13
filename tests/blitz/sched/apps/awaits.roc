app [Model, main] {
	pf: platform "../../../../platforms/blitz/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.App
import core.Ctx
import core.Io
import core.Http
import html.Html exposing [attr, el, on_click, text, text_of]

# Await blocks on the Blitz platform (docs/BOINK_TASK_WRITES.md 4.3, step AW2;
# tests/dvui/sched/awaits.scm): a port of tests/dvui/apps/awaits.roc. The await of
# `#main` is keyed by `key`; its task of key "a" also starts an `io.run!` child. Its
# settled part reads `count` and holds a nested await. The await in the `show` is hidden
# while its task runs. The await in the second `show` is hidden while its task runs, and
# that task ends `Ok` though its wait answered `Canceled` (TC3). HTTP is the script's routes.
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

main_part = |v|
	el(
		"div",
		[],
		[
			el("p", [attr("id", "got")], [text(v), text_of(|m| " n=${m.count.to_str()}")]),
			Html.await(|_| "nested", get!, el("p", [attr("id", "nested")], [text("nested...")]), |n| el("p", [attr("id", "nested")], [text(n)]), |_| text("nested failed")),
		],
	)

view = el(
	"div",
	[],
	[
		el("button", [attr("id", "b"), on_click(|m| { ..m, key: "b" })], [text("b")]),
		el("button", [attr("id", "c"), on_click(|m| { ..m, key: "c" })], [text("c")]),
		el("button", [attr("id", "toggle"), on_click(|m| { ..m, shown: !m.shown })], [text("toggle")]),
		el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text("inc")]),
		el("button", [attr("id", "late-toggle"), on_click(|m| { ..m, late: !m.late })], [text("late")]),
		Html.await(
			|m| m.key,
			main_task!,
			el("p", [attr("id", "loading")], [text("Loading "), text_of(|m| m.key)]),
			main_part,
			|e| el("p", [attr("id", "error")], [text(Str.inspect(e))]),
		),
		Html.show(|m| m.shown, Html.await(|_| "side", get!, el("p", [attr("id", "side")], [text("side...")]), |t| el("p", [attr("id", "side")], [text(t)]), |_| text("side failed"))),
		Html.show(|m| m.late, Html.await(|_| "late", ignore!, el("p", [attr("id", "late")], [text("late...")]), |t| el("p", [attr("id", "late")], [text(t)]), |_| text("late failed"))),
	],
)
