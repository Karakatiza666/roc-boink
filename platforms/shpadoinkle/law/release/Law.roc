## No static render: `render_static` gives "", so check mode reports a broken law.
Law :: [].{
	render : v, s -> Str
	render = |_view, _model| ""
}
