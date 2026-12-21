import core.View
import dvui.Dvui

## A tree of names, of any depth: the data of a view built at run time with `{@render e}`.
Tree := [Leaf(Str), Node(Str, List(Tree))].{
	is_eq : _

	## A tree `depth` levels deep: each level has `width` leaves and one deeper node.
	grow : U64, U64 -> Tree
	grow = |depth, width|
		if depth == 0
			Leaf("end")
		else
			Node("level ${depth.to_str()}", List.repeat(0, width).fold_with_index([grow(depth - 1, width)], |acc, _, i| acc.append(Leaf("leaf ${i.to_str()}"))))

	## The plain DVUI view of a tree, with no state. A leaf has a button with a handler when
	## `armed`: `{@render}` leaves the handler out (D8, D15).
	view : Tree, Bool -> View({})
	view = |t, armed|
		match t {
			Leaf(s) =>
				if armed
					Dvui.row([Dvui.class("leaf")], [Dvui.label([], [Dvui.text(s)]), Dvui.button([Dvui.class("hot"), Dvui.on_click(|st| st)], [Dvui.text("x")])])
				else
					Dvui.label([Dvui.class("leaf")], [Dvui.text(s)])
			Node(s, kids) => Dvui.column([Dvui.class("node")], [Dvui.label([], [Dvui.text(s)])].concat(kids.map(|k| view(k, armed))))
		}
}
