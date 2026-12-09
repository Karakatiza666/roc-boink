app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, text, text_of, on_click]
import core.View
import core.Ctx
import core.Motion
import core.Template
import core.TestHost
import Frame

# Compile check of the golden Frame.roc (`<boink:frame>`, step A9, docs/ANIMATION_DESIGN.md 8.7),
# and expects on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Frame.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Frame.init!(flags, ctx)

view : View(Model)
view = Frame.view

start : Model
start = { bar: Motion.tween({ duration: 200 }), spring: Motion.spring({ stiffness: 100.0, damping: 20.0 }), other: 0 }

# The handler's parameter is the frame time in ms; the subscription is there only while the value moves.
expect {
	h0 = TestHost.start(view, start)
	h1 = h0.fire_on("#go", 0, "click", "")
	h2 = h1.fire_on("frame", 0, "frame", "1000").fire_on("frame", 0, "frame", "1100")
	h3 = h2.fire_on("frame", 0, "frame", "1200.0")
	[h0.count("frame"), h1.count("frame"), h2.count("frame"), h3.count("frame")] == [0, 1, 1, 0]
	and h2.html().contains("<p id=\"bar\">500</p>")
	and h3.html().contains("<p id=\"bar\">1000</p>")
	and h3.lawful()
}

milli : F64 -> Str
milli = |v| (F64.round_to_i64_try(v * 1000.0) ?? 0).to_str()

# The L3 form of the same view (tests/parity/frame/frame_web.roc without its style element).
l3 : View(Model)
l3 = el(
	"div",
	[],
	[
		el("button", [attr("id", "go"), on_click(|m| { ..m, bar: m.bar.to(1.0) })], [text("go")]),
		el("button", [attr("id", "back"), on_click(|m| { ..m, bar: m.bar.to(0.0) })], [text("back")]),
		el("button", [attr("id", "stop"), on_click(|m| { ..m, bar: m.bar.set(m.bar.value()) })], [text("stop")]),
		el("button", [attr("id", "kick"), on_click(|m| { ..m, spring: m.spring.to(100.0) })], [text("kick")]),
		el("button", [attr("id", "inc"), on_click(|m| { ..m, other: m.other + 1 })], [text("other")]),
		Html.scope(
			"bar",
			el(
				"div",
				[],
				[
					Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) })),
					el("p", [attr("id", "bar")], [text_of(|m| milli(m.bar.value()))]),
					el("div", [attr("id", "barbox"), attr_of("style", |m| "width: ${milli(m.bar.value() / 10.0)}px")], []),
				],
			),
		),
		Html.scope(
			"spring",
			el(
				"div",
				[],
				[
					Html.show(|m| m.spring.moving(), Html.on_frame(|t, m| { ..m, spring: m.spring.step(t) })),
					el("p", [attr("id", "spring")], [text_of(|m| milli(m.spring.value()))]),
				],
			),
		),
		Html.scope("other", el("p", [attr("id", "other")], [text_of(|m| m.other.to_str())])),
	],
)

# The same model after the same events on both forms, and the same HTML.
expect {
	run = |v| TestHost.start(v, start).fire_on("#go", 0, "click", "").fire_on("#kick", 0, "click", "").fire_on("frame", 0, "frame", "0").fire_on("frame", 1, "frame", "0").fire_on("frame", 0, "frame", "50").fire_on("frame", 1, "frame", "100")
	a = run(view)
	b = run(l3)
	a.html() == b.html() and a.html().contains("<p id=\"spring\">26424</p>") and a.html().contains("width: 25px")
}

# The subscription ops: code, mode, kind and argument. boink adds its write set above the
# mode bits (E2).
subs : Template(Model) -> List((U8, U32, Str, Str))
subs = |t| Template.ops_of(t).keep_if(|o| o.code == 8).map(|o| (o.code, o.n.bitwise_and(7), o.a, o.b))

# boink lowers `<boink:frame>` to the Sub of `Html.on_frame`.
expect {
	cx = |_| Ctx.none({})
	got = subs(Template.lower(view, cx))
	got == subs(Template.lower(l3, cx)) and got == [(8, 0, "frame", ""), (8, 0, "frame", "")]
}

# The op list boink emits (`Frame.ops`) is the one `Template.lower` makes from the view.
expect {
	cx = |_| Ctx.none({})
	subs(Frame.ops(cx, |_, _| {})) == subs(Template.lower(view, cx))
}
