# 7. A view from data

This lesson builds a view from data with a plain Roc function, and shows it with `{@render}`. Use this for a part of the page whose shape comes from data and that needs no button, such as a menu, a table of contents or a document.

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

`Html.el(tag, attributes, children)` and `Html.text(s)` build elements in Roc. The function calls itself for the items of a group, to any depth. The type `View({})` says that the view has no state, so it cannot change the model.

The view is built again when `menu` changes. To find that change, Boink compares the old and the new value, so the type needs `is_eq : _`.

Compare this with the tree in [Templates, 5. Trees](../05-trees). There, each level could change its own node. Here, the view only shows data. A handler in such a view is left out. See [GUIDE.md](../../../docs/GUIDE.md#a-view-built-from-data-render-e) for more.

## Try it

- Add an item to `drinks` in `Menu.roc`.
- Delete the line `is_eq : _` and run `boink check app.roc`.
- Use `"ol"` instead of `"ul"` in the function to number the items.

Next: [Motion, 1. Transitions](../../motion/01-transitions)
