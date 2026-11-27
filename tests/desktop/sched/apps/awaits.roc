app [Model, init!, view] {
	pf: platform "../../../../platforms/desktop/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.Ctx
import core.Io
import html.Html exposing [attr, el, on_click, text, text_of]

# Await blocks on the desktop platform (docs/BOINK_TASK_WRITES.md 4.3, step AW2;
# tests/desktop/sched/awaits.txt): a port of tests/dvui/apps/awaits.roc. The await of
# `#main` is keyed by `key`; its task of key "a" also starts an `io.run!` child. Its
# settled part reads `count` and holds a nested await. The await in the `show` is hidden
# while its task runs. HTTP is the script's routes.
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
		Html.await(
			|m| m.key,
			main_task!,
			el("p", [attr("id", "loading")], [text("Loading "), text_of(|m| m.key)]),
			main_part,
			|e| el("p", [attr("id", "error")], [text(Str.inspect(e))]),
		),
		Html.show(|m| m.shown, Html.await(|_| "side", get!, el("p", [attr("id", "side")], [text("side...")]), |t| el("p", [attr("id", "side")], [text(t)]), |_| text("side failed"))),
	],
)
