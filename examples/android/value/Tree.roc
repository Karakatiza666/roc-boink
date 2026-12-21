import core.View
import mobile.Mobile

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

	## The plain view of a tree, with no state: a recursive function of Mobile builders.
	view : Tree -> View({})
	view = |t|
		match t {
			Leaf(s) => Mobile.text([], [View.text(s)])
			Node(s, kids) => Mobile.column([Mobile.spacing(2), Mobile.padding(Axes({ horizontal: 8, vertical: 0 }))], [Mobile.text([Mobile.text_style(LabelLarge)], [View.text(s)])].concat(kids.map(view)))
		}

	## A leaf with a handler: `{@render}` leaves the handler out (the check build tells it).
	with_handler : Str -> View({})
	with_handler = |s| Mobile.button([Mobile.on_click(|st| st)], [View.text(s)])
}
