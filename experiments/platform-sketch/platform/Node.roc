import Ctx

Node(s) := [Text(Str), Button(Str, Box((Ctx(s) => (s -> s)))), Many(List(Node(s)))].{
	text : Str -> Node(s)
	text = |t| Text(t)

	button : Str, (Ctx(s) => (s -> s)) -> Node(s)
	button = |label, h| Button(label, Box.box(h))

	many : List(Node(s)) -> Node(s)
	many = |xs| Many(xs)
}
