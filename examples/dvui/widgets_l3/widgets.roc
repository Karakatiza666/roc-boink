app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Asset
import pf.Desktop
import "assets/dot.png" as dot_png : List(U8)
import dvui.Style
import dvui.Theme
import dvui.Color
import core.View
import core.Ctx
import core.Lens
import core.Input

# The batch 2A widgets in one window: a menu bar (a submenu, accelerator hints), typed
# shortcuts, tabs, a split pane with a model-owned ratio, rich text with a link, a radio
# group, a progress bar driven by a slider, icons and an image, expanders, a popover, a
# hover popover, a context menu and a modal dialog. The image is compiled into the app
# (an embedded asset): zig build dvui-run -Ddvui -Dapp=examples/dvui/widgets_l3/widgets.roc
# The "Data" tab has the batch 3B widgets: a sortable table, a canvas to draw on with the
# pointer, a plot, a form field, a combo box, a list to reorder by dragging, a drop
# target for files, toasts, and the style presets. The "More" tab has widgets 3: a tree
# view, a color picker, a range slider, a toggle switch, a flow justified Between, an
# `animate` reveal and a transition, a table with resizable, aligned columns; the window
# focus and appearance subscriptions write the status line there.
Row : { id : U64, city : Str, people : U64 }

Item : { path : Str, name : Str, depth : U32, dir : Bool }

Model : {
	tab : Str,
	ratio : F64,
	level : F64,
	color : Str,
	confirm : Bool,
	pop : Bool,
	status : Str,
	saved : U64,
	rows : List(Row),
	points : List((F64, F64)),
	city : Str,
	order : List(Str),
	toasts : List(Str),
	files : List(Item),
	file : Str,
	paint : Color,
	lo : F64,
	hi : F64,
	wifi : Bool,
	reveal : Bool,
	look : Str,
	focused : Bool,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([dot])
	{
		tab: "home",
		ratio: 0.35,
		level: 40,
		color: "g",
		confirm: False,
		pop: False,
		status: "Ready",
		saved: 0,
		rows: [
			{ id: 1, city: "Lisbon", people: 545 },
			{ id: 2, city: "Tbilisi", people: 1202 },
			{ id: 3, city: "Oslo", people: 709 },
			{ id: 4, city: "Quito", people: 2011 },
			{ id: 5, city: "Hanoi", people: 8053 },
		],
		points: [],
		city: "",
		order: ["Write", "Review", "Ship"],
		toasts: [],
		files: [
			{ path: "src", name: "src", depth: 0, dir: True },
			{ path: "src/main.roc", name: "main.roc", depth: 1, dir: False },
			{ path: "src/ui", name: "ui", depth: 1, dir: True },
			{ path: "src/ui/view.roc", name: "view.roc", depth: 2, dir: False },
			{ path: "docs", name: "docs", depth: 0, dir: True },
			{ path: "docs/intro.md", name: "intro.md", depth: 1, dir: False },
			{ path: "README.md", name: "README.md", depth: 0, dir: False },
		],
		file: "",
		paint: Rgb(40, 100, 220),
		lo: 20,
		hi: 80,
		wifi: True,
		reveal: False,
		look: "",
		focused: True,
	}
}

# `assets/dot.png`, compiled into the executable: the app reads no file to show it.
dot : Asset
dot = Asset.from_bytes("dot", dot_png)

say : Str -> (Model -> Model)
say = |t| |m| { ..m, status: t }

save : Model -> Model
save = |m| { ..m, saved: m.saved + 1, status: "Saved (${(m.saved + 1).to_str()})" }

menus : View(Model)
menus =
	Dvui.menu_bar([
		Dvui.menu(
			"File",
			[
				Dvui.menu_item([Dvui.accel("Ctrl+S"), Dvui.on_click(save)], [Dvui.text("Save")]),
				Dvui.menu("Recent", [Dvui.menu_item([Dvui.on_click(say("Opened notes.txt"))], [Dvui.text("notes.txt")]), Dvui.menu_item([Dvui.on_click(say("Opened plan.md"))], [Dvui.text("plan.md")])]),
				Dvui.separator({}),
				Dvui.menu_item([Dvui.accel("Ctrl+D"), Dvui.on_click(|m| { ..m, confirm: True })], [Dvui.text("Delete...")]),
			],
		),
		Dvui.menu("Help", [Dvui.menu_item([Dvui.accel("F1"), Dvui.on_click(say("No help yet"))], [Dvui.text("Contents")])]),
	])

home : View(Model)
home =
	Dvui.column(
		[Dvui.gap(10), Dvui.pad(8)],
		[
			Dvui.label(
				[],
				[
					Dvui.text("Widgets with "),
					Dvui.span([Dvui.weight(Bold)], [Dvui.text("typed props")]),
					Dvui.text(", "),
					Dvui.span([Dvui.fg(Rgb(200, 60, 30))], [Dvui.text("spans")]),
					Dvui.text(" and "),
					Dvui.link("a link", say("Link clicked")),
					Dvui.text("."),
				],
			),
			Dvui.radio_group(
				[Dvui.id("color"), Dvui.selected_of(|m| m.color), Dvui.on_pick(|k, m| { ..m, color: k, status: "Color ${k}" })],
				[Dvui.option("r", "Red"), Dvui.option("g", "Green"), Dvui.option("b", "Blue")],
			),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.slider(0, 100, [Dvui.id("level"), Dvui.width(Px(180)), Dvui.step(1), Dvui.number_of(|m| m.level), Dvui.on_slide(|v, m| { ..m, level: v })]),
					Dvui.text_of(|m| "${m.level.to_str()}%"),
				],
			),
			Dvui.progress_of(|m| m.level / 100, [Dvui.width(Px(240))]),
			Dvui.row(
				[Dvui.gap(10), Dvui.align(Center)],
				[
					Dvui.icon(Check, [Dvui.height(Px(20))]),
					Dvui.icon(AddUser, [Dvui.height(Px(20))]),
					Dvui.icon(Cog, [Dvui.height(Px(20))]),
					Dvui.image(dot, []),
				],
			),
			Dvui.expander("Details", [], [Dvui.label([], [Dvui.text("An expander keeps its open state in the host unless open_of is given.")])]),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.popover(
						[Dvui.open_of(|m| m.pop), Dvui.on_dismiss(|m| { ..m, pop: False }), Dvui.placement(Below), Dvui.pad(10), Dvui.gap(6)],
						Dvui.button([Dvui.on_click(|m| { ..m, pop: !m.pop })], [Dvui.text("Options")]),
						[Dvui.label([], [Dvui.text("A popover")]), Dvui.button([Dvui.on_click(|m| { ..m, pop: False, status: "Applied" })], [Dvui.text("Apply")])],
					),
					Dvui.popover([], Dvui.label([Dvui.pad(4)], [Dvui.text("Hover me")]), [Dvui.label([Dvui.pad(4)], [Dvui.text("A hover popover")])]),
					Dvui.context_menu(
						[Dvui.menu_item([Dvui.on_click(say("Copied"))], [Dvui.text("Copy")]), Dvui.menu_item([Dvui.on_click(say("Pasted"))], [Dvui.text("Paste")])],
						Dvui.label([Dvui.pad(4)], [Dvui.text("Right-click me")]),
					),
				],
			),
		],
	)

cities : List(Str)
cities = ["Lisbon", "Tbilisi", "Oslo", "Quito", "Hanoi", "Lima", "Lyon"]

sort_rows : U64, Dvui.SortDir, Model -> Model
sort_rows = |col, dir, m| {
	asc =
		match col {
			0 => m.rows.sort_by(|r| r.id)
			1 => m.rows.sort_by(city_key)
			_ => m.rows.sort_by(|r| r.people)
		}
	{ ..m, rows: if (dir == Desc) asc.rev() else asc }
}

# Orders cities by their first three letters (enough for the demo's list).
city_key : Row -> U64
city_key = |r| {
	b = r.city.to_utf8()
	byte = |i| (b.get(i) ?? 0).to_u64()
	byte(0) * 65536 + byte(1) * 256 + byte(2)
}

# A stroke: the press takes the pointer (`capture`), so the drag's moves come here wherever it
# goes; each move adds every point of its frame (`samples`).
draw_start : Input.PointerEvent, Model -> Model
draw_start = |e, m| { ..m, points: [(e.local.x, e.local.y)] }

draw_move : Input.PointerEvent, Model -> Model
draw_move = |e, m|
	if e.buttons.primary {
		{ ..m, points: m.points.concat(e.samples.map(|p| (p.local_x, p.local_y))) }
	} else {
		m
	}

data : View(Model)
data =
	Dvui.column(
		[Dvui.gap(8), Dvui.pad(8), Dvui.width(Fill)],
		[
			Dvui.table(
				[Dvui.id("cities"), Dvui.height(Px(120)), Dvui.gap(6), Dvui.on_sort(sort_rows)],
				Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
				|r| r.id.to_str(),
				[
					{ title: "#", width: Fit, cell: Dvui.text_of(|r| r.id.to_str()) },
					{ title: "City", width: Fill, cell: Dvui.text_of(|r| r.city) },
					{ title: "People (k)", width: Fit, cell: Dvui.text_of(|r| r.people.to_str()) },
				],
			),
			Dvui.row(
				[Dvui.gap(8)],
				[
					Dvui.canvas(
						[Dvui.id("sketch"), Dvui.width(Px(200)), Dvui.height(Px(110)), Dvui.bg(Token(SurfaceSubtle)), Dvui.radius(4), Dvui.on_pointer_down({ capture: Bool.True, lock: Bool.False, samples: Bool.False }, draw_start), Dvui.on_pointer_samples(draw_move)],
						|m| [Label({ x: 6, y: 4, text: "Draw here", color: Token(TextMuted) }), Polyline({ points: m.points, width: 2, color: Token(Primary) })],
					),
					Dvui.plot([Dvui.width(Px(200)), Dvui.height(Px(110))], |m| [{ label: "level", points: [(0, 0), (1, m.level / 2), (2, m.level), (3, m.level / 3)], color: Token(Primary) }]),
				],
			),
			Dvui.row(
				[Dvui.gap(12)],
				[
					Dvui.field(
						"City",
						Dvui.text_input([
							Dvui.id("city"),
							Dvui.width(Px(160)),
							Dvui.value_of(|m| m.city),
							Dvui.on_input(|v, m| { ..m, city: v }),
							Dvui.suggest_of(|m| if (m.city == "") [] else cities.keep_if(|c| c.starts_with(m.city))),
							Dvui.on_suggest(|v, m| { ..m, status: "Picked ${v}" }),
						]),
					),
					Dvui.reorder([Dvui.id("steps"), Dvui.width(Px(120))], Lens.new(|m| m.order, |m, f| { ..m, order: f(m.order) }), |s| s, Dvui.label([], [Dvui.text_of(|s| s)])),
					Dvui.column(
						[Dvui.id("drop"), Dvui.style(Style.card), Dvui.on_files(|fs, m| { ..m, status: "Dropped ${Str.join_with(fs, ", ")}" })],
						[Dvui.icon(Download, [Dvui.height(Px(20))]), Dvui.text("Drop files here")],
					),
				],
			),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.button([Dvui.styled(Style.primary), Dvui.on_click(|m| { ..m, toasts: m.toasts.append("Toast ${(m.toasts.len() + 1).to_str()}") })], [Dvui.text("Toast")]),
					Dvui.button([Dvui.styled(Style.danger), Dvui.on_click(|m| { ..m, toasts: [] })], [Dvui.text("Clear")]),
					Dvui.button([Dvui.styled(Style.quiet), Dvui.a11y("Settings")], [Dvui.icon(Cog, [])]),
					Dvui.label([Dvui.style(Style.badge)], [Dvui.text("3B")]),
				],
			),
			Dvui.toasts(
				Lens.new(|m| m.toasts, |m, f| { ..m, toasts: f(m.toasts) }),
				|t| t,
				Dvui.row([Dvui.pad(10), Dvui.radius(6), Dvui.bg(Token(SurfaceInverse)), Dvui.fg(Token(TextInverse)), Dvui.on_click_remove({})], [Dvui.text_of(|t| t)]),
			),
		],
	)

more : View(Model)
more =
	Dvui.column(
		[Dvui.gap(8), Dvui.pad(8), Dvui.width(Fill)],
		[
			Dvui.label([Dvui.id("look")], [Dvui.text_of(|m| "${m.look}, ${if (m.focused) "focused" else "in the background"}")]),
			Dvui.row(
				[Dvui.gap(12)],
				[
					Dvui.tree_view(
						[Dvui.id("files"), Dvui.width(Px(170)), Dvui.height(Px(150)), Dvui.border(1, Token(Border)), Dvui.selected_of(|m| m.file), Dvui.on_pick(|k, m| { ..m, file: k, status: "Opened ${k}" })],
						Lens.new(|m| m.files, |m, f| { ..m, files: f(m.files) }),
						{ key: |i| i.path, depth: |i| i.depth, branch: |i| i.dir },
						Dvui.row([Dvui.gap(4)], [Dvui.label([], [Dvui.text_of(|i| i.name)])]),
					),
					Dvui.color_picker([Dvui.id("paint"), Dvui.color_of(|m| m.paint), Dvui.on_color(|c, m| { ..m, paint: c })]),
				],
			),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.range_slider(0, 100, [Dvui.id("span"), Dvui.width(Px(180)), Dvui.range_step(1), Dvui.range_of(|m| (m.lo, m.hi)), Dvui.on_range(|a, b, m| { ..m, lo: a, hi: b })]),
					Dvui.text_of(|m| "${m.lo.to_str()} to ${m.hi.to_str()}"),
					Dvui.toggle_switch([Dvui.id("wifi"), Dvui.checked_of(|m| m.wifi), Dvui.on_toggle(|v, m| { ..m, wifi: v, status: if (v) "Wi-Fi on" else "Wi-Fi off" })], [Dvui.text("Wi-Fi")]),
				],
			),
			Dvui.flow(
				[Dvui.width(Fill), Dvui.gap(6), Dvui.justify(Between)],
				[
					Dvui.label([Dvui.style(Style.badge), Dvui.bg_of(|m| m.paint), Dvui.transition(250)], [Dvui.text("paint")]),
					Dvui.label([Dvui.style(Style.badge)], [Dvui.text("between")]),
					Dvui.label([Dvui.style(Style.badge)], [Dvui.text("flow")]),
				],
			),
			Dvui.table(
				[Dvui.id("sizes"), Dvui.height(Px(90)), Dvui.resizable({}), Dvui.col_align([Start, End])],
				Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
				|r| r.id.to_str(),
				[
					{ title: "City", width: Px(120), cell: Dvui.text_of(|r| r.city) },
					{ title: "People (k)", width: Fill, cell: Dvui.text_of(|r| r.people.to_str()) },
				],
			),
			Dvui.button([Dvui.id("reveal"), Dvui.transition(150), Dvui.hover(Dvui.bg(Token(PrimaryWeak))), Dvui.on_click(|m| { ..m, reveal: !m.reveal })], [Dvui.text("Reveal")]),
			Dvui.show(|m| m.reveal, Dvui.animate(Vertical, 250, [Dvui.style(Style.card)], [Dvui.text("Grown in with animate (instant with reduced motion).")])),
		],
	)

panes : View(Model)
panes =
	Dvui.split(
		Horizontal,
		[Dvui.id("split"), Dvui.width(Fill), Dvui.height(Px(260)), Dvui.ratio_of(|m| m.ratio), Dvui.on_split(|r, m| { ..m, ratio: r })],
		Dvui.column([Dvui.pad(8)], [Dvui.label([], [Dvui.text("Left pane")]), Dvui.text_of(|m| "ratio ${m.ratio.to_str()}")]),
		Dvui.column([Dvui.pad(8)], [Dvui.label([], [Dvui.text("Right pane")])]),
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Widgets"), Dvui.size(560, 520), Dvui.theme_auto(Theme.light, Theme.dark)],
		[
			Dvui.column(
				[Dvui.gap(6), Dvui.width(Fill)],
				[
					menus,
					Dvui.tabs(
						[Dvui.id("tabs"), Dvui.width(Fill)],
						|m| m.tab,
						|k, m| { ..m, tab: k },
						[{ key: "home", title: "Home", content: home }, { key: "panes", title: "Panes", content: panes }, { key: "data", title: "Data", content: data }, { key: "more", title: "More", content: more }],
					),
					Dvui.label([Dvui.id("status"), Dvui.pad(4)], [Dvui.text_of(|m| m.status)]),
					Dvui.show(
						|m| m.confirm,
						Dvui.dialog(
							[Dvui.pad(16), Dvui.gap(10), Dvui.transition(150), Dvui.on_dismiss(|m| { ..m, confirm: False, status: "Kept" })],
							[
								Dvui.label([], [Dvui.text("Delete the file?")]),
								Dvui.row(
									[Dvui.gap(8)],
									[
										Dvui.button([Dvui.on_click(|m| { ..m, confirm: False, status: "Deleted" })], [Dvui.text("Delete")]),
										Dvui.button([Dvui.on_click(|m| { ..m, confirm: False, status: "Kept" })], [Dvui.text("Cancel")]),
									],
								),
							],
						),
					),
					Dvui.shortcut([Ctrl], S, save),
					Dvui.shortcut([Ctrl], D, |m| { ..m, confirm: True }),
					Dvui.shortcut([], F1, say("No help yet")),
					Dvui.on_window_focus(|f, m| { ..m, focused: f }),
					Dvui.on_appearance(|a, m| { ..m, look: "${if (a.scheme == Dark) "Dark" else "Light"}, scale ${a.scale.to_str()}${if (a.reduced_motion) ", reduced motion" else ""}" }),
				],
			),
		],
	)
