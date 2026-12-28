Tree := { name : Str, kids : List(Tree) }.{
	sample : Tree
	sample = Tree.{ name: "r", kids: [Tree.{ name: "a", kids: [Tree.{ name: "b", kids: [] }] }] }

	other : Tree
	other = Tree.{ name: "s", kids: [Tree.{ name: "a", kids: [Tree.{ name: "b", kids: [] }] }] }
}
