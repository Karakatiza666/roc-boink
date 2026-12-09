app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q2d (docs/gpu/blitz-design.md 12, "Desktop work queue"): a disabled
# `fieldset` disables the form controls inside it, except those in its first `legend`, as
# HTML specifies and browsers do (Blitz patch 0023): no click, no focus, `:disabled`. The
# fieldset's `disabled` follows the model, and a button is inserted into it while it is
# disabled (fieldset.txt).
Model : { off : Bool, extra : Bool, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { off: True, extra: False, log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button { font-size: 14px; padding: 2px 8px; margin: 4px; }
	\\#fs { margin: 8px; padding: 4px; border: 1px solid rgb(150, 150, 150); }
	\\#fs :disabled { color: rgb(160, 160, 160); }
	\\#fs :enabled { color: rgb(0, 90, 0); }
	\\#fs:disabled { background: rgb(240, 240, 240); }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "forms")],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "toggle"), attr("type", "button"), Html.on_click(|m| { ..m, off: !m.off })], [text("Toggle")]),
			el("button", [attr("id", "add"), attr("type", "button"), Html.on_click(|m| { ..m, extra: !m.extra })], [text("Add")]),
			el(
				"fieldset",
				[attr("id", "fs"), Html.bool_of("disabled", |m| m.off), Html.on_click(|m| note(m, "fs"))],
				[
					el("legend", [], [el("button", [attr("id", "legend-btn"), attr("type", "button"), Html.on_click(|m| note(m, "legend"))], [text("Legend")])]),
					el("button", [attr("id", "in-btn"), attr("type", "button"), Html.on_click(|m| note(m, "in"))], [text("In")]),
					el("input", [attr("id", "in-text"), attr("type", "text")], []),
					Html.show(|m| m.extra, el("button", [attr("id", "extra"), attr("type", "button"), Html.on_click(|m| note(m, "extra"))], [text("Extra")])),
				],
			),
			el("button", [attr("id", "after"), attr("type", "button"), Html.on_click(|m| note(m, "after"))], [text("After")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
		],
	)
