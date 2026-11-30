import html.Html exposing [attr, class, el, text, text_of]
import ui.Ui
import core.View
import core.Lens

## The `packages/ui` components in one page, shared by the web app (app.roc,
## examples/widgets/specs/widgets.scm) and the desktop app (desktop.roc, tests/desktop/m5/ui-*.scm):
## a select, a menu, a dialog, toasts (the menu's Save shows one), a slider, a colour picker,
## a tree view and a table. The popups, the dialog and the toasts have enter and leave
## transitions (`Ui.css`; tests/parity/ui).
Widgets :: [].{
	Person : { id : U64, name : Str, age : U64, city : Str }

	Model : {
		fruit : Ui.Select,
		menu : Ui.Menu,
		dialog : Ui.Dialog,
		toasts : Ui.Toasts,
		volume : Ui.Slider,
		color : Ui.Color,
		tree : Ui.Tree,
		table : Ui.Table,
		people : List(Widgets.Person),
		log : Str,
		name : Str,
	}

	## The model, with `n` people in the table.
	init : U64 -> Widgets.Model
	init = |n| {
		fruit: Ui.select_state("pear"),
		menu: Ui.menu_state,
		dialog: Ui.dialog_state,
		toasts: Ui.toasts_state,
		volume: Ui.slider_state(40),
		color: Ui.color_state("#3366cc"),
		tree: Ui.tree_state,
		table: Ui.table_state(28, 168),
		people: (0.U64..<n).iter().map(|i| person(i)).collect(),
		log: "",
		name: "",
	}

	view : View(Widgets.Model)
	view =
		el(
			"div",
			[attr("id", "widgets")],
			[
				el("style", [], [text(Ui.css)]),
				el("style", [], [text(css)]),
				el("p", [attr("id", "status")], [text_of(status)]),
				el(
					"div",
					[class("row")],
					[
						Ui.select("fruit|fruit", "fruit", fruit_lens, |_| fruits),
						Ui.menu("file", "File", menu_lens, menu_items),
						el("button", [attr("id", "open-dialog"), attr("type", "button"), Ui.open_dialog(dialog_lens, "dlg", "#open-dialog")], [text("Rename…")]),
					],
				),
				el("div", [class("row")], [Ui.slider("volume", "Volume", volume_lens, { min: 0, max: 100, step: 5 }), el("span", [attr("id", "volume-out")], [text_of(|m| m.volume.value.to_str())])]),
				el(
					"div",
					[class("row")],
					[
						Ui.color_picker("color", color_lens),
						Ui.tree("tree|tree", "files", "Files", tree_lens, |_| files),
					],
				),
				Ui.table("table", "people", table_lens, people_lens, |p| p.id.to_str(), columns),
				Ui.dialog(
					"dlg",
					dialog_lens,
					"Rename",
					[
						el("input", [attr("id", "dlg-name"), Html.prop_of("value", |m| m.name), Html.on_input(|v, m| { ..m, name: v })], []),
						el(
							"div",
							[class("row")],
							[
								el("button", [attr("id", "dlg-cancel"), attr("type", "button"), Ui.close_dialog(dialog_lens)], [text("Cancel")]),
								el("button", [attr("id", "dlg-ok"), attr("type", "button"), Html.on_click(|m| { ..m, log: "renamed ${m.name}" }), Ui.close_dialog(dialog_lens)], [text("OK")]),
							],
						),
					],
				),
				Ui.toasts("toasts", toasts_lens),
			],
		)
}

css : Str
css =
	\\body { margin: 0; font-family: sans-serif; font-size: 14px; }
	\\#widgets { padding: 8px; }
	\\#status { margin: 0 0 8px 0; height: 18px; }
	\\.row { display: flex; gap: 12px; align-items: flex-start; margin-bottom: 10px; }
	\\#files { width: 180px; }
	\\#people { width: 460px; }

status : Widgets.Model -> Str
status = |m| "fruit ${m.fruit.value}; volume ${m.volume.value.to_str()}; color ${Ui.color_hex(m.color)}; file ${m.tree.selected}; ${m.log}"

person : U64 -> Widgets.Person
person = |i| {
	names = ["Ada", "Brian", "Chen", "Dora", "Emil", "Fay", "Goran", "Hana"]
	cities = ["Oslo", "Lima", "Pune", "Kyiv", "Baku"]
	{ id: i, name: "${names.get(i % 8) ?? "X"} ${i.to_str()}", age: 20 + (i * 7) % 50, city: cities.get(i % 5) ?? "X" }
}

fruits : List(Ui.Option)
fruits = [
	{ value: "apple", label: "Apple" },
	{ value: "banana", label: "Banana" },
	{ value: "cherry", label: "Cherry" },
	{ value: "pear", label: "Pear" },
	{ value: "plum", label: "Plum" },
]

menu_items : List(Ui.MenuItem(Widgets.Model))
menu_items = [
	{ label: "New", act: |m| { ..m, log: "new" } },
	{ label: "Open", act: |m| { ..m, log: "open" } },
	{ label: "Save", act: |m| { ..m, log: "save", toasts: Ui.toast(m.toasts, "Saved") } },
	{ label: "Close", act: |m| { ..m, log: "close" } },
]

files : List(Ui.TreeItem)
files = [
	{ id: "src", label: "src", depth: 0 },
	{ id: "main", label: "main.roc", depth: 1 },
	{ id: "lib", label: "lib", depth: 1 },
	{ id: "util", label: "Util.roc", depth: 2 },
	{ id: "docs", label: "docs", depth: 0 },
	{ id: "readme", label: "README.md", depth: 1 },
	{ id: "license", label: "LICENSE", depth: 0 },
]

columns : List(Ui.Column(Widgets.Person))
columns = [
	{ title: "Name", width: 180, cell: text_of(|p| p.name), order: |a, b| cmp_str(a.name, b.name) },
	{ title: "Age", width: 80, cell: text_of(|p| p.age.to_str()), order: |a, b| cmp_u64(a.age, b.age) },
	{ title: "City", width: 120, cell: text_of(|p| p.city), order: |a, b| cmp_str(a.city, b.city) },
]

cmp_u64 : U64, U64 -> [Before, Same, After]
cmp_u64 = |a, b| if a < b Before else if a > b After else Same

cmp_str : Str, Str -> [Before, Same, After]
cmp_str = |a, b| {
	x = a.to_utf8()
	y = b.to_utf8()
	n = U64.min(x.len(), y.len())
	orders : List([Before, Same, After])
	orders = (0.U64..<n).iter().map(|i| cmp_u64((x.get(i) ?? 0).to_u64(), (y.get(i) ?? 0).to_u64())).collect()
	first = orders.find_first(|o| o != Same)
	match first {
		Ok(o) => o
		Err(_) => cmp_u64(x.len(), y.len())
	}
}

fruit_lens : Lens(Widgets.Model, Ui.Select)
fruit_lens = Lens.new(|m| m.fruit, |m, f| { ..m, fruit: f(m.fruit) })

menu_lens : Lens(Widgets.Model, Ui.Menu)
menu_lens = Lens.new(|m| m.menu, |m, f| { ..m, menu: f(m.menu) })

dialog_lens : Lens(Widgets.Model, Ui.Dialog)
dialog_lens = Lens.new(|m| m.dialog, |m, f| { ..m, dialog: f(m.dialog) })

toasts_lens : Lens(Widgets.Model, Ui.Toasts)
toasts_lens = Lens.new(|m| m.toasts, |m, f| { ..m, toasts: f(m.toasts) })

volume_lens : Lens(Widgets.Model, Ui.Slider)
volume_lens = Lens.new(|m| m.volume, |m, f| { ..m, volume: f(m.volume) })

color_lens : Lens(Widgets.Model, Ui.Color)
color_lens = Lens.new(|m| m.color, |m, f| { ..m, color: f(m.color) })

tree_lens : Lens(Widgets.Model, Ui.Tree)
tree_lens = Lens.new(|m| m.tree, |m, f| { ..m, tree: f(m.tree) })

table_lens : Lens(Widgets.Model, Ui.Table)
table_lens = Lens.new(|m| m.table, |m, f| { ..m, table: f(m.table) })

people_lens : Lens(Widgets.Model, List(Widgets.Person))
people_lens = Lens.new(|m| m.people, |m, f| { ..m, people: f(m.people) })
