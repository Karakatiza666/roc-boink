# Crash of Roc nightly-2026-11-18-a520eed (SIGSEGV in post-check lambda_solve) on
# `roc build --opt=speed --target=wasm32 --wasm-memory=0 --wasm-stack-size=1048576
# docs/repro/roc-lambda-solve-crash.roc`. nightly-2026-10-11-7d256b9 builds it.
# Trigger: a recursive effectful function that returns a tuple (or a record) and
# takes an effectful callback, called from two `on_click_await` handlers in an
# `each` item. In this file, one handler or a U64 result builds. examples/tasks_l3/app.roc
# crashes the same way; there a U64 result alone is not enough, and no small
# workaround was found. Not yet reported upstream.
app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [each, el, on_click_await, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Await

Row : { id : Str, text : Str }

Model : { rows : List(Row) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| { rows: [{ id: "r0", text: "r0" }] }

rows : Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

deep! : Await, U64, (Await => {}) => (U64, U64)
deep! = |aw, n, wait!| {
	(good, all) =
		if n == 0 {
			wait!(aw)
			(0, 0)
		} else {
			deep!(aw, n - 1, wait!)
		}
	(good + 1, all + 1)
}

task! : Await, U64 => (Row -> Row)
task! = |aw, _ms| {
	(good, all) = deep!(aw, 3, |a| a.sleep!(1))
	|r| { id: r.id, text: "${good.to_str()}/${all.to_str()}" }
}

item : View(Row)
item = el("li", [], [
	text_of(|r| r.text),
	el("button", [on_click_await(|aw| task!(aw, 1))], [text("a")]),
	el("button", [on_click_await(|aw| task!(aw, 2))], [text("b")]),
])

view : View(Model)
view = el("ul", [], [each(rows, |r| r.id, item)])
