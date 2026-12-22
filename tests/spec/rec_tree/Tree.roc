## The data of the recursive part of tests/spec/rec_tree: a node with state and kids.
Tree := { id : U64, open : Bool, kids : List(Tree) }.{
	is_eq : _

	leaf : U64 -> Tree
	leaf = |id| { id, open: Bool.True, kids: [] }

	## `n` levels, one kid each, ids from `id`.
	chain : U64, U64 -> Tree
	chain = |id, n| if n <= 1 leaf(id) else { ..leaf(id), kids: [chain(id + 1, n - 1)] }

	## `a` nodes of `b` leaves each under one root: 1 + a + a * b nodes.
	wide : U64, U64 -> Tree
	wide = |a, b| {
		kids = |base, n| List.repeat({}, n).map_with_index(|_, i| base + i)
		{ ..leaf(1), kids: kids(0, a).map(|i| { ..leaf(10 + i), kids: kids(1000 + i * 1000, b).map(leaf) }) }
	}
}
