import core.View
import html.Html

## Views built from data (`{@render e}`, docs/RENDER_VALUE_DESIGN.md): plain Roc, no state.
## The browser and the server build the same nodes from the same data.
Docs := [].{

	## A document: an article with a heading and one paragraph.
	doc : Str -> View({})
	doc = |name|
		Html.el(
			"article",
			[Html.attr("id", "doc-${name}")],
			[Html.el("h2", [], [Html.text("Doc ${name}")]), Html.el("p", [], [Html.text("Text of ${name}.")])],
		)

	## Data that tries to run: a `javascript:` URL, handler attributes (any case), a `script`
	## tag, a tag name with a space and an attribute in it, and text that looks like markup.
	## Nothing of it can run: the printer leaves the attributes out and the name is refused.
	unsafe : Str -> View({})
	unsafe = |text|
		Html.el(
			"div",
			[Html.attr("id", "unsafe")],
			[
				Html.el("a", [Html.attr("id", "u-link"), Html.attr("href", "javascript:alert(1)")], [Html.text("link")]),
				Html.el("b", [Html.attr("id", "u-click"), Html.attr("onclick", "document.title = 'ran'")], [Html.text("click")]),
				Html.el("i", [Html.attr("id", "u-error"), Html.attr("ONERROR", "document.title = 'ran'")], [Html.text("error")]),
				Html.el("script", [Html.attr("id", "u-script")], [Html.text("document.title = 'ran'")]),
				Html.el("b onerror=x", [Html.attr("id", "u-name")], [Html.text("name")]),
				Html.el("p", [Html.attr("id", "u-text")], [Html.text(text)]),
				Html.el("button", [Html.attr("id", "u-handler"), Html.on_click(|s| s)], [Html.text("handler")]),
			],
		)

	## A view `n` elements deep: `div > div > ... > b`.
	nest : U64 -> View({})
	nest = |n|
		if (n <= 1)
			Html.el("b", [], [Html.text("bottom")])
		else
			Html.el("div", [], [nest(n - 1)])
}
