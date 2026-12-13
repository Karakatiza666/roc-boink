app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Router
import pf.Window

# RT11 on the Blitz host (tests/blitz/leave/leave.scm): `<boink:leave>` (L3 `Html.leave`) and the
# window close. The main window has a draft (a Path guard) and a Fragment guard (`anchors`) with a
# fragment link; a preferences window has a note of its own (a Path guard). The argument `handler`
# gives the main window an `on_close`, which runs in place of the question.
Model : { nav : Router.Nav, handler : Bool, prefs : Bool, draft : Str, note : Str, anchors : Bool, closes : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { nav: Router.start("/", 0), handler: args.contains("handler"), prefs: Bool.False, draft: "", note: "", anchors: Bool.False, closes: 0 }

arrived : Str, Model -> Model
arrived = |text, m|
	match Router.event(text) {
		Ok(Nav(e)) => { ..m, nav: Router.apply(m.nav, e) }
		Ok(Held(e)) => { ..m, nav: { ..m.nav, held: Held(e) } }
		Ok(Stay) => { ..m, nav: { ..m.nav, held: None } }
		Err(_) => m
	}

held_text : Model -> Str
held_text = |m|
	match m.nav.held {
		Held(Push(_, u)) => "push ${u}"
		Held(Replace(_, u)) => "replace ${u}"
		Held(Pop(_, u)) => "pop ${u}"
		None => "none"
	}

main_view : View(Model)
main_view =
	el(
		"div",
		[],
		[
			Html.on_port("boink.nav", arrived),
			Html.leave(Path, |m| m.draft != ""),
			Html.leave(Fragment, |m| m.anchors),
			el("input", [attr("id", "draft"), Html.prop_of("value", |m| m.draft), Html.on("input", |v, m| { ..m, draft: v })], []),
			el("button", [attr("id", "anchors"), Html.on_click(|m| { ..m, anchors: !m.anchors })], [text("anchors")]),
			el("button", [attr("id", "open_prefs"), Html.on_click(|m| { ..m, prefs: Bool.True })], [text("Preferences")]),
			el(
				"button",
				[
					attr("id", "stay"),
					Html.on_click_with(
						|m, ctx| {
							Router.stay!(ctx, m.nav)
							m
						},
					),
				],
				[text("stay")],
			),
			el("a", [attr("id", "frag"), attr("href", "#end")], [text("End")]),
			el("p", [attr("id", "held")], [text_of(held_text)]),
			el("p", [attr("id", "closes")], [text_of(|m| "closes: ${m.closes.to_str()}")]),
			el("p", [attr("id", "end")], [text("end")]),
		],
	)

prefs_view : View(Model)
prefs_view =
	el(
		"div",
		[],
		[
			Html.leave(Path, |m| m.note != ""),
			el("input", [attr("id", "note"), Html.prop_of("value", |m| m.note), Html.on("input", |v, m| { ..m, note: v })], []),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Html.show(|m| m.handler, Window.window([attr("id", "main_handled"), Window.title("Leave"), Window.on_close(|m| { ..m, closes: m.closes + 1 })], main_view)),
			Html.show(|m| !m.handler, Window.window([attr("id", "main_plain"), Window.title("Leave")], main_view)),
			Html.show(|m| m.prefs, Window.window([attr("id", "prefs"), Window.title("Preferences"), Window.on_close(|m| { ..m, prefs: Bool.False })], prefs_view)),
		],
	)
