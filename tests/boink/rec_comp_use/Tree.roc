## A tree of names, of any depth, whose nodes have state: the data of a recursive part.
Tree := { id : U64, name : Str, open : Bool, kids : List(Tree) }.{
	is_eq : _

	leaf : U64, Str -> Tree
	leaf = |id, name| { id, name, open: Bool.True, kids: [] }

	## Four levels: `root` with `a` and `b`, `c` in `b`, `d` in `c`.
	sample : Tree
	sample = { ..leaf(1, "root"), kids: [leaf(2, "a"), { ..leaf(3, "b"), kids: [{ ..leaf(4, "c"), kids: [leaf(5, "d")] }] }] }
}
