import core.View
import html.Html

# A document and its plain view, with no state (docs/RENDER_VALUE_DESIGN.md 5, G2).
Doc := { title : Str, paras : List(Str) }.{
	is_eq : _

	make : Str, List(Str) -> Doc
	make = |title, paras| Doc.{ title, paras }

	view : Doc -> View({})
	view = |d| Html.el("article", [], [Html.el("h1", [], [Html.text(d.title)])].concat(d.paras.map(|p| Html.el("p", [], [Html.text(p)]))))
}
