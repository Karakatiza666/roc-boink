app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, each, el, every, on_click, show, text, text_of]
import core.View
import core.Lens
import core.Ctx

# The Joy time example (niclas-ahden/joy) on the block host. An
# `every` node ticks while it is mounted. Pause hides its `show` branch, so
# the block and its timer go away. Unpause mounts a new one.
Moment : { id : Str, level : I64, at : I64 }

Model : { level : I64, now : I64, moments : List(Moment), paused : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { level: 0, now: 0, moments: [], paused: False }

moments_lens : Lens(Model, List(Moment))
moments_lens = Lens.new(|m| m.moments, |m, f| { ..m, moments: f(m.moments) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("h1", [attr("id", "level")], [text_of(|m| "Your excitement level for Roc: ${m.level.to_str()}")]),
			el("p", [], [text("(you don't ever have to close this page if you don't want to)")]),
			el(
				"button",
				[attr("id", "remember"), on_click(|m| { ..m, moments: m.moments.append({ id: m.moments.len().to_str(), level: m.level, at: m.now }) })],
				[text("Remember this moment")],
			),
			el("button", [attr("id", "pause"), on_click(|m| { ..m, paused: !m.paused })], [text_of(|m| if (m.paused) "Get excited!" else "Calm down")]),
			el("div", [attr("id", "moments")], [each(moments_lens, |x| x.id, el("p", [], [text_of(|x| "Level ${x.level.to_str()}, reached at ${x.at.to_str()}")]))]),
			show(|m| !m.paused, every(1000, |t, m| { ..m, level: m.level + 1, now: t })),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
