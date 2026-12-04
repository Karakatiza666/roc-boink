View(s) := [
	Text(Str),
	On((s, View.Ctx(s) -> s)),
].{
	Ctx(s) := { f : s -> {} }

	probe : Str -> View(s)
	probe = |_t| On(|s, _| s)

	render : View(s), s -> Str
	render = |node, _s|
		match node {
			Text(t) => t
			On(_) => ""
		}
}
