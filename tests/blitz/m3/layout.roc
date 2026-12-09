app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Ctx
import core.Lens

# Milestone M3: layout, overlays, scrolling and styles on a real Blitz document, for rect
# and pixel goldens (layout.txt, resize.txt, scroll.txt, overlays.txt, hidpi.txt, css.txt,
# scheme.txt, pixels.txt). The intents of the DVUI layout, flexgrid, overlays, css and
# windows suites (tests/dvui/scripts/*.txt with their goldens): rows, columns, a grid that
# folds at a narrow width, a stack of layers, wrapping text, a scrolling list, tabs, a menu
# and a modal dialog, hover, `:checked`, a dark class and the system colour scheme.
#
# The stylesheet is a `<style>` element with child combinators (`>`): its text is raw text,
# written by the engine with no escapes (the M3 raw-text fix).
Model : { tab : Str, menu : Bool, picked : Str, dialog : Bool, dark : Bool, rows : List(Str), scrolled : U64, resized : U64, saves : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	tab: "a",
	menu: False,
	picked: "",
	dialog: False,
	dark: False,
	rows: (1.U64..=30).iter().map(|i| "row ${i.to_str()}").collect(),
	scrolled: 0,
	resized: 0,
	saves: 0,
}

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\#layout > header { display: flex; gap: 8px; padding: 8px; align-items: center; background: rgb(230, 230, 240); }
	\\#layout > header > .spacer { flex: 1; }
	\\button { font-size: 14px; padding: 2px 8px; border: 1px solid rgb(120, 120, 120); border-radius: 4px; background: rgb(245, 245, 245); }
	\\button.on { background: rgb(40, 100, 220); color: white; }
	\\#grid { display: grid; grid-template-columns: 1fr 2fr; gap: 8px; padding: 8px; }
	\\#grid > .cell { height: 30px; background: rgb(220, 235, 220); }
	\\#stack { position: relative; height: 60px; margin: 0 8px; }
	\\#stack > .layer { position: absolute; }
	\\#l1 { inset: 0; background: rgb(240, 220, 220); }
	\\#l2 { top: 10px; left: 10px; width: 50px; height: 30px; background: rgb(200, 120, 120); }
	\\#wrap { width: 200px; margin: 8px; }
	\\#scroller { height: 100px; overflow: auto; margin: 0 8px; border: 1px solid rgb(180, 180, 180); }
	\\#scroller > .row { height: 20px; padding: 0 4px; }
	\\#pane { padding: 8px; }
	\\#menu { position: absolute; top: 40px; left: 100px; margin: 0; padding: 4px; list-style: none; background: white; border: 1px solid rgb(120, 120, 120); }
	\\#menu > li { padding: 2px 8px; }
	\\#backdrop { position: fixed; inset: 0; background: rgba(0, 0, 0, 0.4); }
	\\#dialog { position: fixed; top: 100px; left: 90px; width: 300px; padding: 16px; background: white; border-radius: 8px; }
	\\.hoverable { margin: 8px; padding: 4px; background: rgb(250, 250, 200); }
	\\.hoverable:hover { background: rgb(255, 200, 0); }
	\\#check:checked + label { color: rgb(0, 128, 0); font-weight: bold; }
	\\#name:focus { outline: 2px solid rgb(40, 100, 220); }
	\\.dark { --fg: rgb(230, 230, 230); --bg: rgb(30, 30, 35); }
	\\#themed { margin: 8px; padding: 4px; color: var(--fg, rgb(20, 20, 20)); background: var(--bg, rgb(240, 240, 240)); }
	\\@media (max-width: 400px) { #grid { grid-template-columns: 1fr; } }
	\\@media (prefers-color-scheme: dark) { body { color: rgb(220, 220, 220); background: rgb(20, 20, 24); } }

rows_lens : Lens(Model, List(Str))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

tab_button : Str, Str -> View(Model)
tab_button = |key, label|
	el("button", [attr("id", "tab-${key}"), attr("type", "button"), Html.class_of(|m| if (m.tab == key) "on" else ""), Html.on_click(|m| { ..m, tab: key })], [text(label)])

view : View(Model)
view =
	el(
		"div",
		[attr("id", "layout"), Html.class_of(|m| if (m.dark) "dark" else "")],
		[
			el("style", [], [text(css)]),
			el(
				"header",
				[],
				[
					tab_button("a", "Tab A"),
					tab_button("b", "Tab B"),
					el("button", [attr("id", "menu-btn"), attr("type", "button"), Html.on_click(|m| { ..m, menu: !m.menu })], [text("Menu")]),
					el("span", [class("spacer")], []),
					el("button", [attr("id", "open"), attr("type", "button"), Html.on_click(|m| { ..m, dialog: True })], [text("Open")]),
				],
			),
			el("main", [attr("id", "grid")], [cell(1), cell(2), cell(3), cell(4)]),
			el("section", [attr("id", "stack")], [el("div", [class("layer"), attr("id", "l1")], []), el("div", [class("layer"), attr("id", "l2")], [])]),
			el("p", [attr("id", "wrap")], [text("A paragraph long enough to wrap onto a few lines inside its two hundred pixels.")]),
			el(
				"div",
				[attr("id", "scroller"), Html.on("scroll", |_, m| { ..m, scrolled: m.scrolled + 1 })],
				[Html.each(rows_lens, |r| r, el("div", [class("row")], [text_of(|r| r)]))],
			),
			el(
				"div",
				[attr("id", "pane")],
				[
					Html.switch(
						|m| m.tab,
						|key|
							if key == "a" {
								el("p", [attr("id", "pane-a")], [text("The first tab.")])
							} else {
								el("p", [attr("id", "pane-b")], [text("The second tab, with more text in it.")])
							},
					),
				],
			),
			el("div", [class("hoverable"), attr("id", "hover")], [text("Hover me")]),
			el(
				"div",
				[attr("id", "checks")],
				[
					el("input", [attr("id", "check"), attr("type", "checkbox")], []),
					el("label", [attr("for", "check"), attr("id", "check-label")], [text("Checked is green")]),
					el("input", [attr("id", "name")], []),
				],
			),
			el(
				"div",
				[attr("id", "themed")],
				[
					text("Themed "),
					el("button", [attr("id", "dark"), attr("type", "button"), Html.on_click(|m| { ..m, dark: !m.dark })], [text("Dark")]),
				],
			),
			el("p", [attr("id", "status")], [text_of(|m| "picked ${m.picked}; scrolled ${(m.scrolled > 0) |> bool_str}; resized ${m.resized.to_str()}; saves ${m.saves.to_str()}")]),
			Html.show(
				|m| m.menu,
				el(
					"ul",
					[attr("id", "menu")],
					[item("New"), item("Open"), item("Close")],
				),
			),
			Html.show(
				|m| m.dialog,
				el(
					"div",
					[attr("id", "modal")],
					[
						el("div", [attr("id", "backdrop"), Html.on_click(|m| { ..m, dialog: False })], []),
						el(
							"div",
							[attr("id", "dialog")],
							[
								el("p", [], [text("A modal dialog. Escape or Close closes it.")]),
								el("button", [attr("id", "close"), attr("type", "button"), Html.on_click(|m| { ..m, dialog: False })], [text("Close")]),
							],
						),
					],
				),
			),
			Html.keyboard("keydown", ["Escape"], Bool.False, |_, m| { ..m, dialog: False, menu: False }),
			Html.keyboard("keydown", ["s"], Bool.False, |k, m| if (k.mods == { ..Html.no_mods, primary: Bool.True }) { ..m, saves: m.saves + 1 } else m),
			Html.on_window("resize", |_, m| { ..m, resized: m.resized + 1 }),
		],
	)

bool_str : Bool -> Str
bool_str = |b| if (b) "yes" else "no"

cell : U64 -> View(Model)
cell = |i| el("div", [class("cell"), attr("id", "cell${i.to_str()}")], [text("cell ${i.to_str()}")])

item : Str -> View(Model)
item = |label| el("li", [attr("id", "item-${label}"), Html.on_click(|m| { ..m, picked: label, menu: False })], [text(label)])
