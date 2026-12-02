app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import html.Html exposing [attr, el, on_file, text, text_of]
import core.View
import core.Ctx

# DF7: the file inputs' role, name, description, states and action (check.py check_files, which
# answers the file chooser with BOINK_CHOOSER).
Model : { name : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "nothing" }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("input", [attr("type", "file"), on_file(|f, m| { ..m, name: f.name })], []),
			el("label", [attr("for", "resume")], [text("Resume")]),
			el("input", [attr("type", "file"), attr("id", "resume")], []),
			el("input", [attr("type", "file"), attr("aria-label", "Locked"), attr("disabled", "")], []),
			el("p", [], [text_of(|m| "picked ${m.name}")]),
		],
	)
