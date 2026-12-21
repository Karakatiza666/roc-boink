## A tree of names, of any depth: the data of a recursive snippet.
Tree := [Leaf(Str), Dir(Str, List(Tree))].{
	is_eq : _

	sample : Tree
	sample = Dir("root", [Leaf("a"), Dir("sub", [Leaf("b")])])

	## The tree one level deeper: `t` in a new directory.
	grow : Tree -> Tree
	grow = |t| Dir("top", [t])
}
