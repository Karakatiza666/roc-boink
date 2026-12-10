app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Theme
import core.View
import core.Ctx
import core.Lens

# CSS M1 (docs/gpu/styling-css.md): the engine in a window. Stylesheets (static and
# from the model), layers, nesting, classes from the model, `:hover` (sampled), `:checked`
# with `+`, structural pseudo-classes, `display: none`, `visibility: hidden`, custom
# properties with fallbacks, media (scheme, width), HTML element names, the
# diagnostics, and a 10,000-row list for the timing line (tests/dvui/scripts/css.scm).
Model : { extra : Str, page : Str, checked : Bool, bad : Bool, sib : Bool, rows : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { extra: "", page: "", checked: False, bad: False, sib: True, rows: ["a", "b", "c"] }

base : Str
base =
	\\@layer base, util;
	\\@layer util { .title { color: #0000ff } }
	\\@layer base { p { color: var(--boink-text); font-size: 13px } }
	\\.title { font-size: 20px; font-weight: bold; text-align: center }
	\\.bar {
	\\	gap: 6px;
	\\	align-items: center;
	\\	& > button { padding: 2px 10px; border-radius: 3px }
	\\	@media (width >= 600px) { gap: 20px }
	\\}
	\\.gone { display: none }
	\\.card { padding: 8px; border: 2px solid var(--boink-border); border-radius: 6px 6px 0 0; background: #e8e8f0; box-shadow: 0 2px 4px rgb(0 0 0 / 0.3) }
	\\.card:hover { background: var(--boink-primary-weak) }
	\\.list > .item:first-child { background: #fafae0 }
	\\.list > .item { padding: 1px 4px }
	\\.page-dark { background: #222222; color: #eeeeee }
	\\@media (prefers-color-scheme: dark) { .title { background: #102030 } }
	\\.vars { --accent: #00aa00; }
	\\.bad { letter-spacing: 2px; font-weight: 500 }

view : View(Model)
view =
	# Labels: the window's sheets read `extra` and `sib`, the page's class `page`; every other
	# part names its field from the root.
	Dvui.scope(
		"extra sib",
		Dvui.window(
			[Dvui.stylesheet(base), Dvui.stylesheet_of(|m| m.extra), Dvui.stylesheet_of(|m| if m.sib "#chk:checked + .after { color: #cc0000; text-decoration: underline }" else ""), Dvui.title("CSS"), Dvui.size(480, 640), Dvui.theme(Theme.light)],
			[
				Dvui.scope(
					"/page",
					Dvui.column(
						[Dvui.id("page"), Dvui.class_of(|m| m.page)],
						[
							Dvui.label([Dvui.id("title"), Dvui.class("title")], [Dvui.text("Title")]),
							Dvui.row(
								[Dvui.id("bar"), Dvui.class("bar")],
								[
									Dvui.button([Dvui.id("swap"), Dvui.on_click(|m| { ..m, extra: if m.extra == "" ".card { padding: 16px }" else "" }).writes("/extra")], [Dvui.text("swap")]),
									Dvui.button([Dvui.id("dark"), Dvui.on_click(|m| { ..m, page: if m.page == "" "page-dark" else "" }).writes("/page")], [Dvui.text("dark")]),
									Dvui.button([Dvui.id("more"), Dvui.on_click(|m| { ..m, rows: many(10000) }).writes("/rows")], [Dvui.text("more")]),
									Dvui.button([Dvui.id("nosib"), Dvui.on_click(|m| { ..m, sib: False }).writes("/sib")], [Dvui.text("nosib")]),
									Dvui.button([Dvui.id("bad"), Dvui.on_click(|m| { ..m, bad: !m.bad }).writes("/bad")], [Dvui.text("bad")]),
									Dvui.scope("/checked", Dvui.checkbox([Dvui.id("chk"), Dvui.checked_of(|m| m.checked), Dvui.on_toggle(|b, m| { ..m, checked: b })], [])),
									Dvui.label([Dvui.id("after"), Dvui.class("after")], [Dvui.text("checked?")]),
								],
							),
							Dvui.label([Dvui.id("gone"), Dvui.class("gone")], [Dvui.text("gone")]),
							Dvui.label([Dvui.id("ghost"), Dvui.style("visibility: hidden")], [Dvui.text("ghost")]),
							Dvui.row([Dvui.id("card"), Dvui.class("card")], [Dvui.label([Dvui.class("cardtext")], [Dvui.text("card")])]),
							Dvui.column(
								[Dvui.id("vars"), Dvui.class("vars")],
								[
									Dvui.label([Dvui.id("accent"), Dvui.style("color: var(--accent, red)")], [Dvui.text("accent")]),
									Dvui.label([Dvui.id("fallback"), Dvui.style("color: var(--nope, var(--boink-danger))")], [Dvui.text("fallback")]),
								],
							),
							Dvui.scope("/bad", Dvui.show(|m| m.bad, Dvui.label([Dvui.id("badlabel"), Dvui.class("bad bg-teal-450")], [Dvui.text("bad")]))),
							Dvui.scope("/rows", Dvui.scroll(Vertical, [Dvui.style("flex: 1")], [Dvui.column([Dvui.id("list"), Dvui.class("list")], [Dvui.each(rows_lens, |r| r, row)])])),
						],
					),
				),
			],
		),
	)

row : View(Str)
row = Dvui.row([Dvui.class("item")], [Dvui.label([], [Dvui.text_of(|r| r)])])

rows_lens : Lens(Model, List(Str))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

many : U64 -> List(Str)
many = |n| {
	var $out = List.with_capacity(n)
	for i in 0..<n {
		$out = $out.append("r${i.to_str()}")
	}
	$out
}
