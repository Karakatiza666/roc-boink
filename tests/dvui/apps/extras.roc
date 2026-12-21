app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Asset
import pf.Desktop
import "../../../examples/dvui/widgets_l3/assets/dot.png" as dot_png : List(U8)
import dvui.Style
import dvui.Theme
import core.View
import core.Ctx
import core.Lens
import core.Input

# Batch 3B on DVUI's testing backend (tests/dvui/scripts/extras.scm) and in a window
# (tests/dvui/window/extras.txt): model-dependent styles (one packed hole), state
# radius/shadow/opacity, grid columns and x-alignment, a sortable culled table, a canvas
# with pointer events, a plot, file drops, accessible names and form fields, image fit,
# drag to reorder, suggestions, toasts, the system scheme, percent sizes, and Tab through
# a culled list.
Row : { id : U64, name : Str, size : U64 }

Model : {
	page : Str,
	sel : Bool,
	pad : U32,
	rows : List(Row),
	sorted : Str,
	points : List((F64, F64)),
	pointer : Str,
	files : Str,
	saved : U64,
	email : Str,
	order : List(Str),
	fruit : Str,
	picked : Str,
	toasts : List(Str),
	scheme : Str,
	tabbed : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([dot])
	var $rows = []
	var $i = 0
	while $i < 100 {
		$rows = $rows.append({ id: $i, name: "item ${(($i * 37) % 100).to_str()}", size: ($i * 13) % 50 })
		$i = $i + 1
	}
	{
		page: "styles",
		sel: Bool.False,
		pad: 4,
		rows: $rows,
		sorted: "",
		points: [],
		pointer: "",
		files: "",
		saved: 0,
		email: "",
		order: ["a", "b", "c", "d"],
		fruit: "",
		picked: "",
		toasts: [],
		scheme: "",
		tabbed: "",
	}
}

# An image compiled into the app (an embedded asset).
dot : Asset
dot = Asset.from_bytes("dot", dot_png)

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

order_lens : Lens(Model, List(Str))
order_lens = Lens.new(|m| m.order, |m, f| { ..m, order: f(m.order) })

toasts_lens : Lens(Model, List(Str))
toasts_lens = Lens.new(|m| m.toasts, |m, f| { ..m, toasts: f(m.toasts) })

go : Str, Str -> View(Model)
go = |key, caption| Dvui.button([Dvui.id("go_${key}"), Dvui.on_click(|m| { ..m, page: key }).writes("page")], [Dvui.text(caption)])

selected : Style
selected = Style.new.bg(Token(PrimaryWeak)).border(1, Token(Primary)).pad(4)

plain : Style
plain = Style.new.pad(4)

styles_page : View(Model)
styles_page =
	Dvui.column(
		[Dvui.id("styles"), Dvui.gap(6)],
		[
			Dvui.scope("/sel", Dvui.row([Dvui.id("pick"), Dvui.style_if(|m| m.sel, selected, plain), Dvui.on_click(|m| { ..m, sel: !m.sel })], [Dvui.text("select me")])),
			Dvui.scope("/pad", Dvui.row([Dvui.id("padded"), Dvui.style_of(|m| Style.new.pad(m.pad).bg(Token(SurfaceSubtle))), Dvui.on_click(|m| { ..m, pad: m.pad + 4 })], [Dvui.text("grow")])),
			Dvui.scope(
				"/sel",
				Dvui.button(
					[Dvui.id("shade"), Dvui.styled_of(|m, st| Style.new.radius(if (st.hovered) 12 else 2).opacity(if (st.hovered) 60 else 100).bg(if (m.sel) Token(Danger) else Token(Primary)).fg(Token(PrimaryText)))],
					[Dvui.text("shade")],
				),
			),
			Dvui.row([Dvui.gap(4)], [Dvui.button([Dvui.id("primary"), Dvui.styled(Style.primary)], [Dvui.text("Primary")]), Dvui.button([Dvui.styled(Style.danger)], [Dvui.text("Danger")]), Dvui.label([Dvui.style(Style.badge)], [Dvui.text("new")])]),
			Dvui.row([Dvui.id("half"), Dvui.width(Pct(50)), Dvui.bg(Token(Control))], [Dvui.text("half")]),
			Dvui.label([Dvui.style(Style.heading), Dvui.line_height(1.6)], [Dvui.text("Heading")]),
		],
	)

grid_page : View(Model)
grid_page =
	Dvui.column(
		[Dvui.id("grids"), Dvui.gap(8), Dvui.width(Fill)],
		[
			Dvui.grid_cols(
				[Px(60), Fill, Fit],
				[Dvui.id("gc"), Dvui.gap(4), Dvui.width(Fill)],
				[
					Dvui.text("a"),
					Dvui.label([Dvui.id("fillcell"), Dvui.bg(Token(Control)), Dvui.width(Fill)], [Dvui.text("fill")]),
					Dvui.text("fit"),
					Dvui.text("b"),
					Dvui.text("second"),
					Dvui.label([Dvui.id("widest")], [Dvui.text("the widest cell")]),
				],
			),
			Dvui.grid(3, [Dvui.id("centered"), Dvui.justify(Center), Dvui.width(Px(300))], [Dvui.label([Dvui.id("c1")], [Dvui.text("x")]), Dvui.text("y"), Dvui.text("z")]),
		],
	)

table_page : View(Model)
table_page =
	Dvui.column(
		[Dvui.gap(4), Dvui.width(Fill), Dvui.height(Fill)],
		[
			Dvui.scope("/sorted", Dvui.label([Dvui.id("sorted")], [Dvui.text_of(|m| m.sorted)])),
			Dvui.scope(
				"/rows /sorted",
				Dvui.table(
					[Dvui.id("tbl"), Dvui.gap(4), Dvui.height(Px(300)), Dvui.on_sort(sort_rows)],
					rows_lens,
					|r| r.id.to_str(),
					[
						{ title: "Id", width: Px(40), cell: Dvui.text_of(|r| r.id.to_str()) },
						{ title: "Name", width: Fill, cell: Dvui.label([Dvui.class("name")], [Dvui.text_of(|r| r.name)]) },
						{ title: "Size", width: Fit, cell: Dvui.text_of(|r| r.size.to_str()) },
					],
				),
			),
		],
	)

sort_rows : U64, Dvui.SortDir, Model -> Model
sort_rows = |col, dir, m| {
	desc = dir == Desc
	rows =
		match col {
			0 => if (desc) m.rows.sort_by_reversed(|r| r.id) else m.rows.sort_by(|r| r.id)
			1 => if (desc) m.rows.sort_by_reversed(|r| (r.id * 37) % 100) else m.rows.sort_by(|r| (r.id * 37) % 100)
			_ => if (desc) m.rows.sort_by_reversed(|r| r.size) else m.rows.sort_by(|r| r.size)
		}
	{ ..m, rows, sorted: "${col.to_str()} ${if (desc) "desc" else "asc"}" }
}

draw_page : View(Model)
draw_page =
	Dvui.column(
		[Dvui.gap(4)],
		[
			Dvui.scope(
				"/points /pointer",
				Dvui.canvas(
					[Dvui.id("cv"), Dvui.width(Px(200)), Dvui.height(Px(120)), Dvui.bg(Token(SurfaceSubtle)), Dvui.on_pointer(Down, on_pointer("down")), Dvui.on_pointer(Move, on_pointer("move")), Dvui.on_pointer(Up, on_pointer("up")), Dvui.on_wheel(on_wheel)],
					|m|
						[
							Rect({ x: 10, y: 10, w: 40, h: 20, fill: Token(Primary) }),
							Frame({ x: 60, y: 10, w: 40, h: 20, width: 2, color: Token(Danger) }),
							Line({ x1: 0, y1: 100, x2: 200, y2: 100, width: 1, color: Default }),
							Label({ x: 110, y: 10, text: "hi", color: Token(Text) }),
							Polyline({ points: m.points, width: 2, color: Token(Focus) }),
						].concat(m.points.map(|(x, y)| Circle({ x, y, r: 3, fill: Token(Primary) }))),
				),
			),
			Dvui.scope("/pointer", Dvui.label([Dvui.id("ptr")], [Dvui.text_of(|m| m.pointer)])),
			Dvui.scope("/points", Dvui.plot([Dvui.id("pl"), Dvui.width(Px(200)), Dvui.height(Px(100))], |m| [{ label: "pts", points: if (m.points.is_empty()) [(0, 0), (1, 1)] else m.points, color: Token(Primary) }])),
		],
	)

on_pointer : Str -> (Input.PointerEvent, Model -> Model)
on_pointer = |ph| |e, m| {
	# A move draws while the primary button is held (a hover move does not).
	draws = ph == "down" or (ph == "move" and e.buttons.primary)
	points = if (draws) m.points.append((e.local.x, e.local.y)) else m.points
	button =
		match e.button {
			Primary => "1"
			Middle => "2"
			Secondary => "3"
			_ => "0"
		}
	{ ..m, points, pointer: "${ph} ${button} n=${points.len().to_str()}" }
}

on_wheel : Input.WheelEvent, Model -> Model
on_wheel = |_, m| { ..m, pointer: "wheel 0 n=${m.points.len().to_str()}" }

forms_page : View(Model)
forms_page =
	Dvui.column(
		[Dvui.gap(6), Dvui.width(Fill)],
		[
			Dvui.scope("/files", Dvui.column([Dvui.id("drop"), Dvui.pad(8), Dvui.bg(Token(SurfaceSubtle)), Dvui.on_files(|fs, m| { ..m, files: Str.join_with(fs, ",") })], [Dvui.text("drop here")])),
			Dvui.label([Dvui.id("outside")], [Dvui.text("outside")]),
			Dvui.scope("/files", Dvui.label([Dvui.id("files")], [Dvui.text_of(|m| m.files)])),
			Dvui.scope("/saved", Dvui.button([Dvui.a11y("Save document"), Dvui.on_click(|m| { ..m, saved: m.saved + 1 })], [Dvui.icon(Save, [])])),
			Dvui.scope("/saved", Dvui.label([Dvui.id("saved")], [Dvui.text_of(|m| "saved ${m.saved.to_str()}")])),
			Dvui.scope("/email", Dvui.field("Email", Dvui.text_input([Dvui.id("email"), Dvui.value_of(|m| m.email), Dvui.on_input(|v, m| { ..m, email: v })]))),
			Dvui.scope(
				"/fruit /picked",
				Dvui.text_input([
					Dvui.id("fruit"),
					Dvui.value_of(|m| m.fruit),
					Dvui.on_input(|v, m| { ..m, fruit: v }),
					Dvui.suggest_of(|m| ["apple", "apricot", "banana"].keep_if(|f| m.fruit != "" and f.starts_with(m.fruit))),
					Dvui.on_suggest(|v, m| { ..m, picked: v }),
				]),
			),
			Dvui.scope("/picked", Dvui.label([Dvui.id("picked")], [Dvui.text_of(|m| "picked ${m.picked}")])),
			Dvui.image(dot, [Dvui.id("cover"), Dvui.width(Px(60)), Dvui.height(Px(20)), Dvui.fit(Cover)]),
			Dvui.scope("/order", Dvui.reorder([Dvui.id("order"), Dvui.width(Px(160))], order_lens, |s| s, Dvui.label([Dvui.class("ord")], [Dvui.text_of(|s| s)]))),
			Dvui.scope("/order", Dvui.label([Dvui.id("orderis")], [Dvui.text_of(|m| Str.join_with(m.order, ""))])),
			Dvui.scope("/toasts", Dvui.button([Dvui.id("toast"), Dvui.on_click(|m| { ..m, toasts: m.toasts.append("saved ${m.toasts.len().to_str()}") })], [Dvui.text("Toast")])),
			Dvui.scope("/toasts", Dvui.toasts(toasts_lens, |t| t, Dvui.row([Dvui.class("toast"), Dvui.pad(8), Dvui.bg(Token(SurfaceInverse)), Dvui.fg(Token(TextInverse)), Dvui.on_click_remove({})], [Dvui.text_of(|t| t)]))),
			Dvui.scope("/scheme", Dvui.label([Dvui.id("scheme")], [Dvui.text_of(|m| "scheme ${m.scheme}")])),
			Dvui.scope("/scheme", Dvui.on_scheme(|s, m| { ..m, scheme: if (s == Dark) "dark" else "light" })),
			Dvui.scope("/files", Dvui.on_files_dropped(|fs, m| { ..m, files: "window ${Str.join_with(fs, ",")}" })),
		],
	)

tab_item : View(Str)
tab_item = Dvui.button([Dvui.class("tb"), Dvui.on_focus(|b, s| if (b) s else s)], [Dvui.text_of(|s| s)])

tabs_lens : Lens(Model, List(Str))
tabs_lens = Lens.new(|_| tab_names, |m, _| m)

tab_names : List(Str)
tab_names = {
	var $out = []
	var $i = 0
	while $i < 80 {
		$out = $out.append("b${$i.to_str()}")
		$i = $i + 1
	}
	$out
}

tab_page : View(Model)
tab_page =
	Dvui.column(
		[Dvui.gap(4)],
		[
			Dvui.button([Dvui.id("first")], [Dvui.text("first")]),
			Dvui.scope("/tabbed", Dvui.scroll(Vertical, [Dvui.id("tlist"), Dvui.height(Px(120)), Dvui.width(Px(200))], [Dvui.column([Dvui.gap(2)], [Dvui.each_any(tabs_lens, |s| s, tab_item)])])),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Extras"), Dvui.size(640, 520), Dvui.theme_auto(Theme.light, Theme.dark)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(6), Dvui.pad(4), Dvui.width(Fill), Dvui.height(Fill)],
				[
					# Labels: the tabs write `page`, the switch reads it. A branch has no scope around it,
					# so its parts name their fields from the root (`/sel`).
					Dvui.row([Dvui.gap(4)], [go("styles", "Styles"), go("grid", "Grid"), go("table", "Table"), go("draw", "Draw"), go("forms", "Forms"), go("tab", "Tab")]),
					Dvui.scope(
						"page",
						Dvui.switch(
							|m| m.page,
							|k|
								match k {
									"grid" => grid_page
									"table" => table_page
									"draw" => draw_page
									"forms" => forms_page
									"tab" => tab_page
									_ => styles_page
								},
						),
					),
				],
			),
		],
	)
