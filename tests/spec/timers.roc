app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, task, text, text_of]
import core.View
import core.Ctx
import core.Io

# The timer and task app of the spec runners (docs/BOINK_SPECS.md 6.3, SP3b):
# "Later" counts up 500 ms after the click (`ctx.after!`: a timer on native and
# the web, a sleep on the Blitz task layer), and a task node "wait" sleeps for
# a second while it is mounted. tests/spec/specs/timers.scm (all four runners),
# tests/dvui/specs/tasks.scm and tests/dvui/specs/real.scm (Blitz and DVUI);
# tests/dvui/apps/spec_timers.roc is the same app in the DVUI vocabulary.
Model : { count : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"button",
				[
					on_click_with(
						|m, ctx| {
							ctx.after!(500, |n| { ..n, count: n.count + 1 })
							m
						},
					),
				],
				[text("Later")],
			),
			el("span", [attr("id", "count")], [text_of(|m| "count ${m.count.to_str()}")]),
			task("wait", |io| io.sleep!(1000)),
		],
	)
