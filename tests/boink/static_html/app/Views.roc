import core.View
import core.Attr

## A view that is a value (`{@render}`), and data with the text of a placeholder.
Views :: [].{
	view : Str -> View({})
	view = |t| View.el("p", [Static("class", "v")], [View.text("A value: <b> ${t}"), View.el("wbr", [], [])])

	sample : Str
	sample = "<wbr boink-part=\"RoutesPage.0\">"
}
