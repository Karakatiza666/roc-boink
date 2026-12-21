import core.View
import html.Html

## A tree of names, of any depth: the data of a view built at run time with `{@render e}`.
Tree := [Leaf(Str), Node(Str, List(Tree))].{
	is_eq : _

	## A tree `depth` levels deep: each level has `width` leaves and one deeper node.
	grow : U64, U64 -> Tree
	grow = |depth, width|
		if (depth == 0)
			Leaf("end")
		else
			Node("level ${depth.to_str()}", List.repeat(0, width).fold_with_index([grow(depth - 1, width)], |acc, _, i| acc.append(Leaf("leaf ${i.to_str()}"))))

	## The plain view of a tree, with no state: a recursive function, so no type or
	## component is needed for each level.
	view : Tree -> View({})
	view = |t|
		match t {
			Leaf(s) => Html.el("li", [Html.class("leaf")], [Html.text(s)])
			Node(s, kids) => Html.el("li", [Html.class("node")], [Html.text(s), Html.el("ul", [], kids.map(view))])
		}
}
