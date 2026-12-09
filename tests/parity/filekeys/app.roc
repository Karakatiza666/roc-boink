app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, el, on_click, show, text, text_of]
import core.View
import core.Ctx

# KB1: Enter and Space on a focused file input are a click, as on the web
# (tests/parity/specs/file_keys.scm, on the web and Blitz hosts). A key subscription that
# prevents the keys stops the click; a file input that the model disables takes no keys.
Model : { clicks : U64, maybe : U64, guard : Bool, locked : Bool, said : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { clicks: 0, maybe: 0, guard: Bool.False, locked: Bool.False, said: "nothing" }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("input", [attr("type", "file"), attr("id", "pick"), on_click(|m| { ..m, clicks: m.clicks + 1 })], []),
			el("p", [attr("id", "clicks")], [text_of(|m| "clicks ${m.clicks.to_str()}")]),
			el("input", [attr("type", "file"), attr("id", "maybe"), bool_of("disabled", |m| m.locked), on_click(|m| { ..m, maybe: m.maybe + 1 })], []),
			el("p", [attr("id", "maybe-clicks")], [text_of(|m| "maybe ${m.maybe.to_str()}")]),
			el("button", [attr("id", "guard"), on_click(|m| { ..m, guard: !m.guard })], [text_of(|m| if m.guard "keys are prevented" else "keys are not prevented")]),
			show(|m| m.guard, Html.keyboard("keydown", ["Enter", " "], Bool.True, |_, m| { ..m, said: "prevented" })),
			Html.keyboard("keydown", ["l"], Bool.False, |_, m| { ..m, locked: Bool.True }),
			el("p", [attr("id", "said")], [text_of(|m| m.said)]),
			el("p", [], [text("end")]),
		],
	)
