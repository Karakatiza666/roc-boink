app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	spec: "../../packages/spec/main.roc",
}

import core.App
import html.Html exposing [attr, el, every, on, on_click, on_file, on_input, on_submit, text, text_of]
import core.View
import core.Ctx
import core.Router
import spec.Native
import "specs/locators.scm" as locators_spec : Str
import "specs/steps.scm" as steps_spec : Str
import "specs/fields.scm" as fields_spec : Str

# The test page of the spec runners (docs/BOINK_SPECS.md 6.1). specs/locators.scm: one
# element for each locator kind (role, label by `<label for>`, `aria-label` and
# `aria-labelledby`, text, test-id, css), an `every` (the test clock) and the port
# `boink.nav` (`navigate`). specs/steps.scm: the steps of tests/spec/Missing.roc
# (focus, blur, select-option, submit, pointer-down, pointer-up, dblclick, marks), press, and
# a file input that counts its `drop` events (`drop` and `files` on it). Each spec runs on
# the native runner (the expect below) and on the web runner (scripts/spec-web.sh),
# with equal verdict lines. specs/fields.scm: the steps of the Blitz spec driver (6.2),
# on the Blitz runner too (scripts/spec-driver.sh); its checkbox counts its `click`
# events, so a `check` that only sets `checked` fails it, and `keys` shows the last
# keydown of the document (`Primary+` and `:code` of `press`, row KE0).
Model : { clicks : U64, name : Str, ticks : U64, at : I64, path : Str, size : Str, sent : Str, downs : U64, ups : U64, taps : U64, doubles : U64, agrees : U64, picked : Str, drops : U64, keys : Str }

start : Model
start = { clicks: 0, name: "", ticks: 0, at: 0, path: "", size: "", sent: "", downs: 0, ups: 0, taps: 0, doubles: 0, agrees: 0, picked: "", drops: 0, keys: "" }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [on_click(|m| { ..m, clicks: m.clicks + 1 })], [text("Add")]),
			el("span", [attr("aria-label", "clicks")], [text_of(|m| m.clicks.to_str())]),
			el(
				"form",
				[on_submit(|v, m| { ..m, sent: v })],
				[
					el("label", [attr("for", "who")], [text("Name")]),
					el("input", [attr("id", "who"), on_input(|v, m| { ..m, name: v })], []),
				],
			),
			el("p", [attr("data-testid", "greeting")], [text_of(|m| "Hello ${m.name}")]),
			el("p", [attr("data-testid", "sent")], [text_of(|m| "sent ${m.sent}")]),
			el(
				"select",
				[attr("aria-label", "Size"), on_input(|v, m| { ..m, size: v })],
				[el("option", [attr("value", "s")], [text("Small")]), el("option", [attr("value", "l")], [text("Large")])],
			),
			el("p", [attr("data-testid", "size")], [text_of(|m| "size ${m.size}")]),
			el("p", [attr("data-testid", "pad"), on("pointerdown", |_, m| { ..m, downs: m.downs + 1 }), on("pointerup", |_, m| { ..m, ups: m.ups + 1 })], [text_of(|m| "downs ${m.downs.to_str()}, ups ${m.ups.to_str()}")]),
			el(
				"div",
				[attr("data-testid", "twice"), on_click(|m| { ..m, taps: m.taps + 1 }), Html.on_dblclick(|m| { ..m, doubles: m.doubles + 1 })],
				[text_of(|m| "clicks ${m.taps.to_str()}, double ${m.doubles.to_str()}")],
			),
			el("input", [attr("type", "checkbox"), attr("aria-label", "Agree"), on("click", |_, m| { ..m, agrees: m.agrees + 1 })], []),
			el("div", [attr("data-testid", "agree-clicks")], [text_of(|m| "clicks ${m.agrees.to_str()}")]),
			el("input", [attr("type", "file"), attr("aria-label", "Pick"), on_file(|info, m| { ..m, picked: info.name }), on("drop", |_, m| { ..m, drops: m.drops + 1 })], []),
			el("div", [attr("data-testid", "picked")], [text_of(|m| "picked ${m.picked}, drops ${m.drops.to_str()}")]),
			el("div", [attr("data-testid", "keys")], [text_of(|m| m.keys)]),
			el("span", [attr("id", "tick-label")], [text("Ticks")]),
			el("output", [attr("aria-labelledby", "tick-label")], [text_of(|m| "${m.ticks.to_str()} at ${m.at.to_str()}")]),
			el("p", [attr("class", "path")], [text_of(|m| "at ${m.path}")]),
			every(100, |t, m| { ..m, ticks: m.ticks + 1, at: t }),
			Html.on_port(
				"boink.nav",
				|text, m|
					match Router.event(text) {
						Ok(Nav(Push(_, u))) | Ok(Nav(Replace(_, u))) | Ok(Nav(Pop(_, u))) => { ..m, path: u }
						_ => m
					},
			),
			Html.on_key_down(|e, m| { ..m, keys: key_text(e) }),
		],
	)

# The last keydown of the document: "KEY CODE", then each modifier that is down.
key_text : Html.KeyEvent -> Str
key_text = |e| {
	mods = [(e.mods.primary, " primary"), (e.mods.shift, " shift"), (e.mods.alt, " alt"), (e.mods.secondary, " secondary")].keep_if(|(held, _)| held).map(|(_, w)| w)
	"${e.key} ${e.code}${Str.join_with(mods, "")}"
}

# The specs on the test host: `roc test tests/spec/spec_page.roc`. A failing spec
# prints its verdict lines.
expect {
	reports = [locators_spec, steps_spec, fields_spec].map(|source| Native.check(source, view, start))
	for report in reports {
		if !report.ok {
			dbg Native.text(report)
		}
	}
	reports.all(|r| r.ok)
}
