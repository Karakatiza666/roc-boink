app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Color
import core.View
import core.Ctx
import core.Lens

# Widgets 3 on DVUI's testing backend (tests/dvui/scripts/widgets3.scm): the window
# subscriptions (on_resize, on_window_focus, on_appearance, on_quit), transitions and
# `animate` (on a virtual clock, reduced motion), a tree view (host and model expansion,
# selection, a culled 300-row tree), the color picker, the range slider, the toggle
# switch, flow justify End/Between/Evenly, and table column resize and alignment.
Item : { path : Str, name : Str, depth : U32, dir : Bool }

Row : { id : U64, name : Str, size : U64 }

Model : {
	page : Str,
	size : Str,
	focus : Str,
	look : Str,
	quit : Str,
	lit : Bool,
	shown : Bool,
	files : List(Item),
	sel : Str,
	opened : List(Str),
	expands : Str,
	big : List(Item),
	color : Color,
	lo : F64,
	hi : F64,
	on : Bool,
	rows : List(Row),
	widths : List(U32),
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	var $big = []
	var $i = 0.U64
	while $i < 100 {
		$big = $big.concat([
			{ path: "d${$i.to_str()}", name: "dir ${$i.to_str()}", depth: 0, dir: Bool.True },
			{ path: "d${$i.to_str()}/a", name: "a", depth: 1, dir: Bool.False },
			{ path: "d${$i.to_str()}/b", name: "b", depth: 1, dir: Bool.False },
		])
		$i = $i + 1
	}
	{
		page: "subs",
		size: "",
		focus: "",
		look: "",
		quit: "",
		lit: Bool.False,
		shown: Bool.False,
		files: [
			{ path: "src", name: "src", depth: 0, dir: Bool.True },
			{ path: "src/main.roc", name: "main.roc", depth: 1, dir: Bool.False },
			{ path: "src/ui", name: "ui", depth: 1, dir: Bool.True },
			{ path: "src/ui/view.roc", name: "view.roc", depth: 2, dir: Bool.False },
			{ path: "README.md", name: "README.md", depth: 0, dir: Bool.False },
		],
		sel: "",
		opened: ["d1"],
		expands: "",
		big: $big,
		color: Rgb(40, 100, 220),
		lo: 20,
		hi: 80,
		on: Bool.False,
		rows: [{ id: 1, name: "one", size: 10 }, { id: 2, name: "two", size: 200 }, { id: 3, name: "three", size: 3000 }],
		widths: [],
	}
}

files_lens : Lens(Model, List(Item))
files_lens = Lens.new(|m| m.files, |m, f| { ..m, files: f(m.files) })

big_lens : Lens(Model, List(Item))
big_lens = Lens.new(|m| m.big, |m, f| { ..m, big: f(m.big) })

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

widths_lens : Lens(Model, List(U32))
widths_lens = Lens.new(|m| m.widths, |m, f| { ..m, widths: f(m.widths) })

item_tree : Dvui.TreeOf(Item)
item_tree = { key: |i| i.path, depth: |i| i.depth, branch: |i| i.dir }

go : Str -> View(Model)
go = |key| Dvui.button([Dvui.id("go_${key}"), Dvui.on_click(|m| { ..m, page: key }).writes("page")], [Dvui.text(key)])

subs_page : View(Model)
subs_page =
	Dvui.column(
		[Dvui.id("subs"), Dvui.gap(4)],
		[
			Dvui.scope("/size", Dvui.label([Dvui.id("size")], [Dvui.text_of(|m| m.size)])),
			Dvui.scope("/focus", Dvui.label([Dvui.id("focus")], [Dvui.text_of(|m| m.focus)])),
			Dvui.scope("/look", Dvui.label([Dvui.id("look")], [Dvui.text_of(|m| m.look)])),
			Dvui.scope("/quit", Dvui.label([Dvui.id("quit")], [Dvui.text_of(|m| m.quit)])),
		],
	)

motion_page : View(Model)
motion_page =
	Dvui.column(
		[Dvui.id("motion"), Dvui.gap(4)],
		[
			# A model color change through a 200 ms transition (the clock: 100 ms a frame).
			Dvui.scope(
				"/lit",
				Dvui.row(
					[Dvui.id("lamp"), Dvui.transition(200), Dvui.pad(8), Dvui.bg_of(|m| if m.lit Rgb(255, 0, 0) else Rgb(0, 0, 255)), Dvui.on_click(|m| { ..m, lit: !m.lit })],
					[Dvui.text("lamp")],
				),
			),
			# State colors of a button through a transition.
			Dvui.button([Dvui.id("soft"), Dvui.transition(200), Dvui.bg(Rgb(200, 200, 200)), Dvui.hover(Dvui.bg(Rgb(0, 200, 0)))], [Dvui.text("soft")]),
			Dvui.scope("/shown", Dvui.button([Dvui.id("reveal"), Dvui.on_click(|m| { ..m, shown: !m.shown })], [Dvui.text("reveal")])),
			Dvui.scope("/shown", Dvui.show(|m| m.shown, Dvui.animate(Fade, 300, [Dvui.id("fader")], [Dvui.text("faded in")]))),
			Dvui.expander("More", [Dvui.id("exp"), Dvui.transition(200)], [Dvui.label([Dvui.id("inner")], [Dvui.text("inside")])]),
		],
	)

tree_page : View(Model)
tree_page =
	Dvui.column(
		[Dvui.id("trees"), Dvui.gap(4), Dvui.width(Fill)],
		[
			Dvui.scope("/sel /expands", Dvui.label([Dvui.id("sel")], [Dvui.text_of(|m| "sel ${m.sel} ${m.expands}")])),
			# Host-owned expansion, selection in the model.
			Dvui.scope(
				"/files /sel /expands",
				Dvui.tree_view(
					[Dvui.id("files"), Dvui.height(Px(140)), Dvui.width(Px(240)), Dvui.selected_of(|m| m.sel), Dvui.on_pick(|k, m| { ..m, sel: k }), Dvui.on_expand(|k, o, m| { ..m, expands: "${m.expands}${if o "+" else "-"}${k}" })],
					files_lens,
					item_tree,
					Dvui.label([Dvui.class("name")], [Dvui.text_of(|i| i.name)]),
				),
			),
			# Model-owned expansion: 300 rows, culled in its scroll.
			Dvui.scope(
				"/big /opened",
				Dvui.tree_view(
					[Dvui.id("big"), Dvui.height(Px(200)), Dvui.width(Fill), Dvui.expanded_of(|m| m.opened), Dvui.on_expand(|k, o, m| { ..m, opened: if o m.opened.append(k) else m.opened.keep_if(|x| x != k) })],
					big_lens,
					item_tree,
					Dvui.label([Dvui.class("bigname")], [Dvui.text_of(|i| i.name)]),
				),
			),
		],
	)

pickers_page : View(Model)
pickers_page =
	Dvui.column(
		[Dvui.id("pickers"), Dvui.gap(6)],
		[
			Dvui.scope("/color /lo /hi /on", Dvui.label([Dvui.id("picked")], [Dvui.text_of(|m| "${m.color.to_wire()} ${m.lo.to_str()}..${m.hi.to_str()} ${if m.on "on" else "off"}")])),
			Dvui.scope("/color", Dvui.color_picker([Dvui.id("cp"), Dvui.color_of(|m| m.color), Dvui.on_color(|c, m| { ..m, color: c })])),
			Dvui.scope("/lo /hi", Dvui.range_slider(0, 100, [Dvui.id("rg"), Dvui.width(Px(200)), Dvui.range_step(1), Dvui.range_of(|m| (m.lo, m.hi)), Dvui.on_range(|a, b, m| { ..m, lo: a, hi: b })])),
			Dvui.scope("/on", Dvui.toggle_switch([Dvui.id("sw"), Dvui.checked_of(|m| m.on), Dvui.on_toggle(|v, m| { ..m, on: v })], [Dvui.text("Wi-Fi")])),
		],
	)

chip : Str -> View(Model)
chip = |t| Dvui.label([Dvui.pad(4), Dvui.bg(Token(Control)), Dvui.width(Px(60))], [Dvui.text(t)])

flows_page : View(Model)
flows_page =
	Dvui.column(
		[Dvui.id("flows"), Dvui.gap(4), Dvui.width(Px(300))],
		[
			Dvui.flow([Dvui.id("fend"), Dvui.width(Fill), Dvui.gap(4), Dvui.justify(End)], [chip("a"), chip("b")]),
			Dvui.flow([Dvui.id("fbetween"), Dvui.width(Fill), Dvui.gap(4), Dvui.justify(Between)], [chip("a"), chip("b"), chip("c")]),
			Dvui.flow([Dvui.id("fevenly"), Dvui.width(Fill), Dvui.gap(4), Dvui.justify(Evenly)], [chip("a"), chip("b")]),
			# Wraps: five 60 px chips with 4 px gaps in 300 px are two lines.
			Dvui.flow([Dvui.id("fwrap"), Dvui.width(Fill), Dvui.gap(4), Dvui.justify(Between)], [chip("1"), chip("2"), chip("3"), chip("4"), chip("5")]),
		],
	)

table_page : View(Model)
table_page =
	Dvui.column(
		[Dvui.id("tables"), Dvui.gap(4), Dvui.width(Px(400))],
		[
			Dvui.scope("/widths", Dvui.label([Dvui.id("widths")], [Dvui.text_of(|m| Str.join_with(m.widths.map(|x| x.to_str()), ","))])),
			Dvui.scope(
				"/rows",
				Dvui.table(
					[Dvui.id("hostcols"), Dvui.height(Px(120)), Dvui.resizable({}), Dvui.col_align([Start, End, Center])],
					rows_lens,
					|r| r.id.to_str(),
					[
						{ title: "Id", width: Px(40), cell: Dvui.text_of(|r| r.id.to_str()) },
						{ title: "Size", width: Px(100), cell: Dvui.label([Dvui.class("size")], [Dvui.text_of(|r| r.size.to_str())]) },
						{ title: "Name", width: Fill, cell: Dvui.text_of(|r| r.name) },
					],
				),
			),
			Dvui.scope(
				"/rows /widths",
				Dvui.table(
					[Dvui.id("modelcols"), Dvui.height(Px(120)), Dvui.column_widths(widths_lens)],
					rows_lens,
					|r| r.id.to_str(),
					[
						{ title: "Id", width: Px(40), cell: Dvui.text_of(|r| r.id.to_str()) },
						{ title: "Name", width: Fill, cell: Dvui.text_of(|r| r.name) },
					],
				),
			),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.size(640, 480)],
		[
			Dvui.column(
				[Dvui.pad(8), Dvui.gap(6), Dvui.width(Fill), Dvui.height(Fill)],
				[
					# Labels: the tabs write `page`, the switch reads it. A branch has no scope around it,
					# so its parts name their fields from the root (`/sel`).
					Dvui.row([Dvui.gap(4)], [go("subs"), go("motion"), go("tree"), go("pickers"), go("flows"), go("table")]),
					Dvui.scope(
						"page",
						Dvui.switch(
							|m| m.page,
							|k|
								match k {
									"motion" => motion_page
									"tree" => tree_page
									"pickers" => pickers_page
									"flows" => flows_page
									"table" => table_page
									_ => subs_page
								},
						),
					),
				],
			),
			Dvui.scope("size", Dvui.on_resize(|w, h, m| { ..m, size: "${w.to_str()}x${h.to_str()}" })),
			Dvui.scope("focus", Dvui.on_window_focus(|f, m| { ..m, focus: "${m.focus}${if f "+" else "-"}" })),
			Dvui.scope(
				"look",
				Dvui.on_appearance(
					|a, m| {
						sch =
							match a.scheme {
								Dark => "dark"
								Light => "light"
							}
						{ ..m, look: "${sch} ${if a.reduced_motion "reduced" else "full"} ${a.scale.to_str()}" }
					},
				),
			),
			Dvui.scope(
				"quit",
				Dvui.on_quit(
					|r, m| {
						why =
							match r {
								System => "system"
								LastWindow => "window"
							}
						{ ..m, quit: why }
					},
				),
			),
		],
	)
