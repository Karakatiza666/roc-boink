app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click, show]
import core.View
import core.Ctx
import core.Io
import html.Anim

# Step A5, the Blitz half (docs/ANIMATION_DESIGN.md 8.4): the tasks of a leaving block
# and of a revived block; revive.txt.
#
# - `#start` starts a task owned by the part's block (`ctx.run!`): it writes `done` after
#   300 ms. The task stops when the part starts to leave (the adapter's `onLeave`), and
#   it does not start again when the part comes back.
# - The part has a task node (`Html.task`): it counts its starts in `starts`, then waits.
#   A task node is a subscription: it stops at the leave and starts again at the revival.
Model : { open : Bool, done : U64, starts : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False, done: 0, starts: 0 }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\#part { width: 100px; height: 40px; background: rgb(0, 0, 255); opacity: 1; transition: opacity 200ms linear; }
	\\#part[data-closed] { opacity: 0; }

later! : Io(Model) => Try({}, [Canceled])
later! = |io| {
	io.sleep!(300)?
	io.write!(|m| { ..m, done: m.done + 1 })
	Ok({})
}

node! : Io(Model) => Try({}, [Canceled])
node! = |io| {
	io.write!(|m| { ..m, starts: m.starts + 1 })
	io.sleep!(600000)?
	Ok({})
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "toggle"), on_click(|m| { ..m, open: !m.open })], [text("toggle")]),
			el("p", [attr("id", "count")], [text_of(|m| "done ${m.done.to_str()}, starts ${m.starts.to_str()}")]),
			show(
				|m| m.open,
				el(
					"div",
					[attr("id", "part"), Html.transition(Anim.css({}))],
					[
						el(
							"button",
							[
								attr("id", "start"),
								Html.on_click_with(
									|m, ctx| {
										ctx.run!(later!)
										m
									},
								),
							],
							[text("start")],
						),
						Html.task("node", node!),
					],
				),
			),
		],
	)
