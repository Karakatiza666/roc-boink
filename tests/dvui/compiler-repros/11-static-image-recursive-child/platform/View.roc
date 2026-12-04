View(s) := [
	Text(Str),
	Show((Str -> Str), View(s)),
	Sub(Str, Str),
].{

	render : View(s), s -> Str
	render = |node, _s|
		match node {
			Text(t) => t
			_ => ""
		}
}
