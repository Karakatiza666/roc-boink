import core.View

## No static render: `render_static` gives "", so check mode reports a broken law.
Law :: [].{
	render : v, s -> Str
	render = |_view, _model| ""

	## No page render either.
	page : v, s -> Str
	page = |_view, _model| ""

	## The roots of a settled table (a stack: the part, then op 0): no render closure.
	settle_roots : View(s) -> List(View(s))
	settle_roots = |part| [part, View.text("")]
}
