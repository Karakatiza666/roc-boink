app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, show, text, text_of]
import core.View
import core.Ctx

# KB10: `autofocus` (tests/parity/specs/autofocus.scm), one app on the web and Blitz hosts. The
# first of two fields with `autofocus` takes the focus when the app starts, and its `focus`
# handler runs (`#seen`; the Blitz host also runs it with "false" at the blur); `#more` shows a
# third one, which then takes no focus.
Model : { more : Bool, seen : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { more: Bool.False, seen: 0 }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("button", [attr("id", "a")], [text("a")]),
			el("input", [attr("id", "t1"), attr("autofocus", ""), Html.on("focus", |v, m| if (v == "false") m else { ..m, seen: m.seen + 1 })], []),
			el("input", [attr("id", "t2"), attr("autofocus", "")], []),
			el("button", [attr("id", "more"), Html.on_click(|m| { ..m, more: Bool.True })], [text("more")]),
			el("p", [attr("id", "seen")], [text_of(|m| "focus ${m.seen.to_str()}")]),
			show(|m| m.more, el("input", [attr("id", "late"), attr("autofocus", "")], [])),
		],
	)
