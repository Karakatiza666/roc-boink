import core.View
import html.Html

## Views built from data, plain recursive Roc (docs/RENDER_VALUE_DESIGN.md): a deep chain, a wide list and
## a view that breaks the content model of HTML.
Shapes := [].{

	## A `div` inside a `p`: the HTML parser of the server page moves the `div` out.
	bad : Str -> View({})
	bad = |word|
		Html.el(
			"div",
			[Html.attr("id", "value")],
			[
				Html.el("label", [], [Html.el("input", [Html.attr("id", "vin")], [])]),
				Html.el("p", [Html.attr("id", "inside")], [Html.el("div", [Html.attr("id", "moved")], [Html.text(word)])]),
			],
		)
}
