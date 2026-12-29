import Ref

## A container that writes down what it owns.
Node :: { name : Str, value : I64, kids : List(Str) }.{
	new : I64 -> Node
	new = |value| { name: "", value, kids: [] }

	plus : Node, Node -> Node
	plus = |a, b| { ..a, value: a.value + b.value }

	add : Node, I64 -> Node
	add = |n, more| { ..n, value: n.value + more }

	to : Node, Ref -> Node
	to = |n, ref| { ..n, kids: n.kids.append("-> ${ref.show()}") }

	## The value of the state that the lens reads.
	read : Node, s, (s, {}, (I64, {} -> (I64, I64)) -> (s, I64)) -> Node
	read = |n, state, lens| { ..n, value: lens(state, {}, |a, _| (a, a)).1 }

	named : Node, Ref -> Node
	named = |n, ref| { ..n, name: ref.show() }

	own : Node, U32, Node -> Node
	own = |n, line, kid| { ..n, kids: n.kids.append("${line.to_str()} ${kid.name}=${kid.value.to_str()}").concat(kid.kids.map(|k| "  ${k}")) }

	kids : Node -> List(Str)
	kids = |n| n.kids
}
