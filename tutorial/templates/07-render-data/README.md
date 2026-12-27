# 7. A view from data

Sometimes the shape of the page is decided by data, and nothing in it needs a button: a menu, a table of contents, a document. A plain Roc function can build the view, and `{@render}` shows it.

`Menu.roc`:

```roc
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
```

`Page.boink`:

```html
<button onclick={|_| menu = Menu.drinks}>Drinks</button>
<button onclick={|_| menu = Menu.food}>Food</button>
<ul>
	{@render Menu.view(menu)}
</ul>
```

`Html.el(tag, attributes, children)` and `Html.text(s)` build elements in Roc. The function calls itself for the items of a group, to any depth. The type `View({})` says that the view has no state: it cannot change the model.

The view is built again when `menu` changes. To know that, boink compares the old and the new value, so the type needs `is_eq : _`.

Compare this with the tree of lesson 5. There, each level could change its own node. Here, the view only shows. A handler in such a view is left out. More in [GUIDE.md](../../../docs/GUIDE.md#a-view-built-from-data-render-e).

## Try it

- Add an item to `drinks` in `Menu.roc`.
- Delete the line `is_eq : _` and run `boink check app.roc`.
- Use `"ol"` instead of `"ul"` in the function to number the items.

Next: [Motion, 1. Transitions](../../motion/01-transitions)
