import core.View
import html.Html

Menu := [Item(Str), Group(Str, List(Menu))].{
	is_eq : _

	view : Menu -> View({})
	view = |menu|
		match menu {
			Item(name) => Html.el("li", [], [Html.text(name)])
			Group(name, items) => Html.el("li", [], [Html.text(name), Html.el("ul", [], List.map(items, view))])
		}

	drinks : Menu
	drinks = Group("Drinks", [Item("Tea"), Group("Coffee", [Item("Espresso"), Item("Filter")])])

	food : Menu
	food = Group("Food", [Item("Soup"), Item("Bread")])
}
