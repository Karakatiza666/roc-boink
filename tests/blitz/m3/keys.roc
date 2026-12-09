app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Attr

# Milestone M3: the keyboard on a real Blitz document (shortcuts.txt, tabbing.txt,
# debounce.txt). The DVUI window intents of tests/dvui/window/windows.txt (a shortcut
# with Ctrl, the window's own key handling) and widgets (focus order), and the scheduler
# suite's search (tests/dvui/sched/search.scm: typing restarts a debounced task, in real
# time here) in `packages/html`.
Model : { saves : U64, f2 : U64, log : List(Str), query : Str, results : Str, runs : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { saves: 0, f2: 0, log: [], query: "", results: "", runs: 0 }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

field : Str, List(Attr(Model)) -> View(Model)
field = |id, extra|
	el("input", [attr("id", id), Html.on("focus", |v, m| if (v == "true") note(m, "focus ${id}") else m)].concat(extra), [])

view : View(Model)
view =
	el(
		"div",
		[attr("id", "keys")],
		[
			el("style", [], [text("body { margin: 0; font-size: 14px; } input, button, textarea { display: block; margin: 4px; font-size: 14px; }")]),
			field("a", []),
			field("b", []),
			el("button", [attr("id", "c"), attr("type", "button"), Html.on("focus", |v, m| if (v == "true") note(m, "focus c") else m)], [text("C")]),
			field("skipped", [attr("tabindex", "-1")]),
			field("off", [attr("disabled", "")]),
			el("textarea", [attr("id", "e"), Html.on("focus", |v, m| if (v == "true") note(m, "focus e") else m)], []),
			el(
				"input",
				[
					attr("id", "q"),
					attr("placeholder", "Search"),
					Html.prop_of("value", |m| m.query),
					Html.on_input_latest(
						"search",
						|s, m| { ..m, query: s, results: "searching" },
						|s, io| {
							io.sleep!(150)?
							io.write!(|m| { ..m, results: "results for ${s}", runs: m.runs + 1 })
							Ok({})
						},
					),
				],
				[],
			),
			el("p", [attr("id", "results")], [text_of(|m| "${m.results} (${m.runs.to_str()} done)")]),
			el("p", [attr("id", "saves")], [text_of(|m| "saves ${m.saves.to_str()}, f2 ${m.f2.to_str()}")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
			# Ctrl+S saves; a plain `s` still types (no prevent).
			Html.keyboard("keydown", ["s"], Bool.False, |k, m| if (k.mods == { ..Html.no_mods, primary: Bool.True }) { ..m, saves: m.saves + 1 } else m),
			# F2 is the app's: its default is prevented.
			Html.keyboard("keydown", ["F2"], Bool.True, |_, m| { ..m, f2: m.f2 + 1 }),
		],
	)
