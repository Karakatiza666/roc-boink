app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Io

# KT6: after a trap outside a task the web runtime starts a fresh instance on the same page,
# up to the mount option `restarts` (tests/spec/specs/restart*.scm). Each crash depends on
# the model or the URL, so the compiler cannot see it coming.
Model : { count : U64, bad : Bool }

main = App.{ init!, view }

# A mount after `#arm` (the URL holds "boom") traps in the reply of `current_url!`, during
# the mount.
init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.current_url!(|u| |m| if (u.contains("boom")) crash_with(m, "a mount crashed") else m)
	{ count: 0, bad: Bool.False }
}

# The model, unless its count is below a million: then a Roc crash.
crash_with : Model, Str -> Model
crash_with = |m, what| {
	if m.count < 1_000_000 {
		crash what
	}
	m
}

# A task that crashes (K5: it ends the task only).
crash_task! : Io(Model) => Try({}, [Canceled])
crash_task! = |io| {
	if io.read!(|m| m.count) < 1_000_000 {
		crash "a task crashed"
	}
	Ok({})
}

# A task that writes after a wait on the test clock.
later! : Io(Model) => Try({}, [Canceled])
later! = |io| {
	io.sleep!(1000)?
	io.write!(|m| { ..m, count: m.count + 1000 })
	Ok({})
}

button : Str, Attr(Model) -> View(Model)
button = |id, handler| el("button", [attr("id", id), handler], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("inc", on_click(|m| { ..m, count: m.count + 1 })),
			button("crash", on_click(|m| crash_with(m, "a handler crashed"))),
			button("bad", on_click(|m| { ..m, bad: Bool.True })),
			button(
				"arm",
				on_click_with(
					|m, ctx| {
						ctx.push_url!("/boom")
						m
					},
				),
			),
			# A reply that comes after a restart (serve.mjs answers /after/MS after MS ms of real
			# time), and a task that waits on the test clock.
			button(
				"late",
				on_click_with(
					|m, ctx| {
						ctx.get!("/after/300", |_| |n| { ..n, count: n.count + 100 })
						ctx.run!(later!)
						m
					},
				),
			),
			button(
				"task",
				on_click_with(
					|m, ctx| {
						ctx.run!(crash_task!)
						m
					},
				),
			),
			el("p", [attr("id", "count")], [text_of(|m| if (m.bad) crash_with(m, "the view crashed").count.to_str() else m.count.to_str())]),
		],
	)
