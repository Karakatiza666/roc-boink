Tree := { id : U64, name : Str, open : Bool, likes : U64, kids : List(Tree) }.{
	is_eq : _

	leaf : U64, Str -> Tree
	leaf = |id, name| { id, name, open: Bool.True, likes: 0, kids: [] }

	sample : Tree
	sample = {
		..leaf(1, "project"),
		kids: [
			{ ..leaf(2, "src"), kids: [leaf(4, "main.roc"), leaf(5, "Page.boink")] },
			leaf(3, "README.md"),
		],
	}
}
