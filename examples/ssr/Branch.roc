## The data of the recursive component Bough.boink: a node of a tree of any depth.
Branch := { id : U64, open : Bool, kids : List(Branch) }.{
	is_eq : _

	leaf : U64 -> Branch
	leaf = |id| { id, open: Bool.True, kids: [] }

	## `n` levels, one kid each, ids from `id`.
	chain : U64, U64 -> Branch
	chain = |id, n| if (n <= 1) leaf(id) else { ..leaf(id), kids: [chain(id + 1, n - 1)] }
}
