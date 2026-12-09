app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, bool_of, el, on_click, on_file, text, text_of]
import core.View
import core.Ctx

# The app of tests/blitz/specs/file_input.scm (DF7): file inputs with no label, with a label,
# disabled by the model, and with a `style` from the model.
Model : { name : Str, locked : Bool, pad : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { name: "none", locked: Bool.False, pad: 0 }

view : View(Model)
view =
	el(
		"div",
		[attr("style", "font-size: 14px; display: grid; gap: 4px")],
		[
			el("input", [attr("type", "file"), attr("id", "plain"), on_file(|f, m| { ..m, name: f.name })], []),
			el("div", [], [el("label", [attr("for", "resume")], [text("Resume")]), el("input", [attr("type", "file"), attr("id", "resume"), attr("multiple", "")], [])]),
			el("input", [attr("type", "file"), attr("id", "locked"), attr("aria-label", "Locked"), bool_of("disabled", |m| m.locked)], []),
			el("input", [attr("type", "file"), attr("id", "styled"), attr("aria-label", "Styled"), attr_of("style", |m| "width: 200px; color: navy; padding-left: ${m.pad.to_str()}px")], []),
			el("p", [attr("id", "name"), attr("style", "margin: 0")], [text_of(|m| m.name)]),
			el("button", [on_click(|m| { ..m, locked: Bool.True, pad: 10 })], [text("Lock")]),
		],
	)
