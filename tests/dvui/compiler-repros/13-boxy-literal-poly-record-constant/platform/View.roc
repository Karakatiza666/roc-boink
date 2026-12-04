View(s) := [
	Text(Str),
	TextOf((s -> Str)),
].{
	text_of : (s -> Str) -> View(s)
	text_of = |f| TextOf(f)

	render : View(s), s -> Str
	render = |node, s|
		match node {
			Text(t) => t
			TextOf(f) => f(s)
		}
}
