app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on, on_blur, text_of]
import core.Ctx
import core.View

# The app of tests/spec/specs/focus.scm (FS1): two fields, each with a focus and a blur
# handler, and a log of the counts. The Blitz router also gives the `focus` handler "false"
# on a blur (the DVUI meaning, tests/blitz/m3/focus.scm), so that call does not count.
# tests/spec/focus/dvui.roc is the same app in the DVUI vocabulary.
Model : { first_in : U64, first_out : U64, second_in : U64, second_out : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { first_in: 0, first_out: 0, second_in: 0, second_out: 0 }

log : Model -> Str
log = |m| "first in ${m.first_in.to_str()}, first out ${m.first_out.to_str()}, second in ${m.second_in.to_str()}, second out ${m.second_out.to_str()}"

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("input", [attr("id", "first"), attr("aria-label", "First"), on("focus", |d, m| if d == "false" m else { ..m, first_in: m.first_in + 1 }), on_blur(|m| { ..m, first_out: m.first_out + 1 })], []),
			el("input", [attr("id", "second"), attr("aria-label", "Second"), on("focus", |d, m| if d == "false" m else { ..m, second_in: m.second_in + 1 }), on_blur(|m| { ..m, second_out: m.second_out + 1 })], []),
			el("p", [attr("id", "log")], [text_of(log)]),
		],
	)
