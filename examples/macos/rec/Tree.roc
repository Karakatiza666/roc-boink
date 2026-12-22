## A tree of nodes of any depth, each with its own `open` flag: the data of a recursive part.
Tree := { id : U64, name : Str, open : Bool, kids : List(Tree) }.{
	is_eq : _

	leaf : U64, Str -> Tree
	leaf = |id, name| { id, name, open: Bool.True, kids: [] }

	## Three levels: `root` with `a` and `b`, and `c` in `b`.
	sample : Tree
	sample = { ..leaf(1, "root"), kids: [leaf(2, "a"), { ..leaf(3, "b"), kids: [leaf(4, "c")] }] }

	## A chain of `n` nodes below the node `id`.
	chain : U64, U64 -> Tree
	chain = |id, n|
		if n == 0 {
			leaf(id, "end")
		} else {
			{ ..leaf(id, "d"), kids: [Tree.chain(id + 1, n - 1)] }
		}
}
