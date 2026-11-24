import core.View
import core.Attr
import html.Html exposing [el, on_click, text_of]

# A plain layer 3 view on its own model, for `{@render Plain.view at plain}`.
Plain :: [].{
	Model : { n : I64 }

	view : View(Model)
	view = el("button", [Attr.Static("class", "plain"), on_click(|m| { n: m.n + 1 })], [text_of(|m| m.n.to_str())])
}
