import core.View
import html.Html

## A view built from data that is `n` elements deep: `div > div > ... > b`.
Shapes := [].{
	nest : U64 -> View({})
	nest = |n|
		if (n <= 1)
			Html.el("b", [Html.attr("id", "bottom")], [Html.text("bottom")])
		else
			Html.el("div", [], [nest(n - 1)])
}
