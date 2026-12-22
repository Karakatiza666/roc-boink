## A node of a tree of any depth: its name, whether it is open, and its kids.
Tree := { id : U64, name : Str, open : Bool, kids : List(Tree) }.{
	is_eq : _

	leaf : U64, Str -> Tree
	leaf = |id, name| { id, name, open: Bool.True, kids: [] }

	## The tree at the start: a small source folder.
	sample : Tree
	sample = {
		..leaf(1, "project"),
		kids: [
			{ ..leaf(2, "src"), kids: [leaf(4, "main.roc"), { ..leaf(5, "views"), kids: [leaf(6, "Page.boink")] }] },
			leaf(3, "README.md"),
		],
	}
}
