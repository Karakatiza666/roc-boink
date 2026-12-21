import core.View
import html.Html

## Views built from data, plain recursive Roc (docs/RENDER_VALUE_DESIGN.md): a deep chain, a wide list and
## a view that breaks the content model of HTML.
Shapes := [].{
	## `n` levels of `li > ul > li > ...`: 2n + 1 elements, n deep in Roc.
	chain : U64 -> View({})
	chain = |n|
		if n == 0
			Html.el("li", [Html.class("leaf")], [Html.text("bottom")])
		else
			Html.el("li", [], [Html.el("ul", [], [chain(n - 1)])])

	## `n` list items: n + 1 elements.
	wide : U64 -> View({})
	wide = |n| Html.el("ul", [], List.repeat(0, n).map_with_index(|_, i| Html.el("li", [], [Html.text(i.to_str())])))

	## A well formed view with a field, a word, a handler (left out: no state) and a `javascript:` URL.
	good : Str -> View({})
	good = |word|
		Html.el(
			"div",
			[Html.attr("id", "value")],
			[
				Html.el("label", [], [Html.el("input", [Html.attr("id", "vin")], [])]),
				Html.el("p", [Html.attr("id", "moved")], [Html.text(word)]),
				Html.el("button", [Html.attr("id", "hbtn"), Html.on_click(|s| s)], [Html.text("handler")]),
				Html.el("a", [Html.attr("id", "hlink"), Html.attr("href", "javascript:alert(1)")], [Html.text("link")]),
			],
		)

	## A card of a title and a list: the key of `{@render Shapes.card(title, names)}` holds both, and the view holds the title.
	card : Str, List(Str) -> View({})
	card = |title, names| Html.el("div", [], [Html.el("h2", [], [Html.text(title)]), Html.el("ol", [], names.map(|s| Html.el("li", [], [Html.text(s)])))])
}
