## A tree of names (docs/RENDER_VALUE_DESIGN.md 12): the data of the recursive snippet of the
## page /rectree.
Outline := [Leaf(Str), Dir(Str, List(Outline))].{
	is_eq : _

	sample : Outline
	sample = Dir("root", [Leaf("a"), Dir("sub", [Leaf("b")])])

	## The tree one level deeper: `t` in a new directory.
	grow : Outline -> Outline
	grow = |t| Dir("top", [t])
}
