app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q3a and Q3b (docs/gpu/blitz-design.md 12, "Desktop work queue"): a
# focus asked for from code (`Ctx.focus!`) does nothing when the target is not a focusable
# area (a disabled control), as `focus()` in HTML; a `tabindex="-1"` element takes it
# (Blitz patch 0031). A field disabled while it has the focus loses it, with `change` and
# `blur`, HTML's focus fixup (0032; focus.txt).
Model : { off : Bool, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { off: False, log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button, input { font-size: 14px; padding: 2px 8px; margin: 4px; }
	\\#box { width: 60px; height: 20px; margin: 4px; background: rgb(220, 220, 240); }

focus_button : Str, Str -> View(Model)
focus_button = |id, target|
	el(
		"button",
		[
			attr("id", id),
			attr("type", "button"),
			Html.on_click_with(
				|m, ctx| {
					Ctx.focus!(ctx, target)
					m
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view =
	el(
		"div",
		[attr("id", "focus")],
		[
			el("style", [], [text(css)]),
			el(
				"input",
				[
					attr("id", "field"),
					attr("type", "text"),
					Html.bool_of("disabled", |m| m.off),
					Html.on_key(|e, m| if e.key == "Enter" { note({ ..m, off: True }, "enter") } else { m }),
					Html.on("change", |value, m| note(m, "change ${value}")),
					Html.on_blur(|m| note(m, "blur")),
				],
				[],
			),
			el("button", [attr("id", "off-btn"), attr("type", "button"), attr("disabled", "")], [text("Off")]),
			el("div", [attr("id", "box"), attr("tabindex", "-1")], [text("Box")]),
			focus_button("focus-off", "#off-btn"),
			focus_button("focus-box", "#box"),
			focus_button("focus-field", "#field"),
			el("button", [attr("id", "enable"), attr("type", "button"), Html.on_click(|m| { ..m, off: False })], [text("Enable")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
		],
	)
