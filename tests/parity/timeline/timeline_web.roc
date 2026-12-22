app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, on_click, text, text_of]
import core.View
import core.Ctx
import core.Timeline

# A play head in the model (`core.Timeline`, docs/KEYFRAMES_DESIGN.md 1.3) stepped by the
# frame clock. One app on two hosts, held to the same values by tests/parity/specs/timeline.scm.
#
# `both` has two passes of 200 ms that alternate, `once` one pass of 200 ms. Each has a
# frame subscription in a `show` on `moving()`, in a label scope of its field. `#head` is in
# ms; `#value` and `#eased` are in thousandths; `#keys` and `#eased` are tracks.
Model : { both : Timeline, once : Timeline }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	both: Timeline.new({ duration: 200, repeat: Times(2), alternate: Bool.True }),
	once: Timeline.new({ duration: 200 }),
}

whole : F64 -> Str
whole = |v| (F64.round_to_i64_try(v) ?? 0).to_str()

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\p { margin: 0; height: 20px; }
	\\#bar { height: 10px; background: rgb(0, 0, 255); }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "play"), on_click(|m| { ..m, both: m.both.play() })], [text("play")]),
			el("button", [attr("id", "reverse"), on_click(|m| { ..m, both: m.both.reverse() })], [text("reverse")]),
			el("button", [attr("id", "stop"), on_click(|m| { ..m, both: m.both.stop() })], [text("stop")]),
			el("button", [attr("id", "seek"), on_click(|m| { ..m, both: m.both.seek(150.0) })], [text("seek")]),
			el("button", [attr("id", "finish"), on_click(|m| { ..m, both: m.both.finish() })], [text("finish")]),
			el("button", [attr("id", "once"), on_click(|m| { ..m, once: m.once.play() })], [text("once")]),
			Html.scope(
				"both",
				el(
					"div",
					[],
					[
						Html.show(|m| m.both.moving(), Html.on_frame(|t, m| { ..m, both: m.both.step(t) })),
						el("p", [attr("id", "head")], [text_of(|m| whole(m.both.head()))]),
						el("p", [attr("id", "value")], [text_of(|m| whole(m.both.value() * 1000.0))]),
						el("p", [attr("id", "keys")], [text_of(|m| whole(m.both.keys([(0, 0.0), (0.5, 100.0), (1, 40.0)])))]),
						el("p", [attr("id", "eased")], [text_of(|m| whole(m.both.eased(CubicOut, [(0, 0.0), (1, 1000.0)])))]),
						el("div", [attr("id", "bar"), attr_of("style", |m| "width: ${whole(m.both.value() * 100.0)}px")], []),
					],
				),
			),
			Html.scope(
				"once",
				el(
					"div",
					[],
					[
						Html.show(|m| m.once.moving(), Html.on_frame(|t, m| { ..m, once: m.once.step(t) })),
						el("p", [attr("id", "last")], [text_of(|m| whole(m.once.value() * 1000.0))]),
					],
				),
			),
		],
	)
