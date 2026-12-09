app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_file, text, text_of]
import core.View
import core.Ctx

# DF7: the file inputs' role, name, description, states and action (check.py check_files, which
# answers the file chooser with BOINK_CHOOSER). KB1: Enter and Space on the focused one pick
# again; `picks` counts the picks. AX3: an `<a>` with no `href` and a click handler is a link
# named from its text, as in Chromium and Firefox; its name follows its text.
Model : { name : Str, picks : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "nothing", picks: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("input", [attr("type", "file"), on_file(|f, m| { ..m, name: f.name, picks: m.picks + 1 })], []),
			el("label", [attr("for", "resume")], [text("Resume")]),
			el("input", [attr("type", "file"), attr("id", "resume")], []),
			el("input", [attr("type", "file"), attr("aria-label", "Locked"), attr("disabled", "")], []),
			el("a", [attr("tabindex", "0"), Html.on("click", |_, m| { ..m, name: "menu" })], [text_of(|m| if (m.name == "menu") "Close menu" else "Open menu")]),
			el("p", [], [text_of(|m| "picked ${m.name} ${m.picks.to_str()}")]),
		],
	)
