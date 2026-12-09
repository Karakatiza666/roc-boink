app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, show, text, text_of]
import core.View
import core.Ctx

# KB1 (summary half) and the render law's rule for `details` (tests/parity/specs/details.scm
# on the web and Blitz hosts, dialog_law.scm on the web): Enter, Space and a click on the first
# summary toggle `open`, which the law does not compare. The summary's click handler re-renders
# the view.
Model : { clicks : U64, guard : Bool, said : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { clicks: 0, guard: Bool.False, said: "nothing" }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"details",
				[attr("id", "d")],
				[
					el("summary", [attr("id", "s"), on_click(|m| { ..m, clicks: m.clicks + 1 })], [text("More")]),
					el("p", [attr("id", "inside")], [text("inside")]),
				],
			),
			el(
				"details",
				[attr("id", "o"), attr("open", "")],
				[
					el("summary", [attr("id", "os")], [text("Open")]),
					el("summary", [attr("id", "second")], [text("Second")]),
				],
			),
			el("summary", [attr("id", "outside")], [text("Outside")]),
			el("p", [attr("id", "clicks")], [text_of(|m| "clicks ${m.clicks.to_str()}")]),
			el("button", [attr("id", "guard"), on_click(|m| { ..m, guard: !m.guard })], [text_of(|m| if m.guard "keys are prevented" else "keys are not prevented")]),
			show(|m| m.guard, Html.keyboard("keydown", ["Enter", " "], Bool.True, |_, m| { ..m, said: "prevented" })),
			el("p", [attr("id", "said")], [text_of(|m| m.said)]),
			# A dialog's `open` is still compared: its form closes it, and the law fails (dialog_law.scm, web).
			el("dialog", [attr("id", "dlg"), attr("open", "")], [el("form", [attr("method", "dialog")], [el("button", [attr("id", "close-dlg")], [text("Close")])])]),
		],
	)
