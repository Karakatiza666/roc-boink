app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.Ctx
import core.Io
import core.View

# A keyed task node (docs/BOINK_CONSOLIDATE.md 4.2, steps X0 and X1). The effect is in a
# `show`; each key starts its task, which writes `started` and the key it saw, defers a
# write of `ended` (a defer applies when the task is canceled too) and then waits. A new
# key cancels the running task and starts one for the new key; the host keeps one template
# for every key. tests/e2e/effect_l3_test.roc counts the compiles, the starts and the cancels.
Model : { on : Bool, key : Str, started : U64, ended : U64, seen : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { on: Bool.False, key: "a", started: 0, ended: 0, seen: "" }

run! : Str, Io(Model) => Try({}, [Canceled])
run! = |k, io| {
	io.write!(|m| { ..m, started: m.started + 1, seen: k })
	io.defer!(|m| { ..m, ended: m.ended + 1 })
	io.sleep!(600000)?
	Ok({})
}

view : View(Model)
view = el(
	"div",
	[],
	[
		el("button", [attr("id", "on"), Html.on_click(|m| { ..m, on: Bool.True })], [text("on")]),
		el("button", [attr("id", "b"), Html.on_click(|m| { ..m, key: "b" })], [text("b")]),
		el("button", [attr("id", "c"), Html.on_click(|m| { ..m, key: "c" })], [text("c")]),
		Html.show(|m| m.on, Html.effect(|m| m.key, run!)),
		el("p", [attr("id", "started")], [text_of(|m| m.started.to_str())]),
		el("p", [attr("id", "ended")], [text_of(|m| m.ended.to_str())]),
		el("p", [attr("id", "seen")], [text_of(|m| m.seen)]),
	],
)
