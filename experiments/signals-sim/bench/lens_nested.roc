# Three composed modify lenses (field, list index, field) through a boxed handler: still in place.
Todo : { title : Str, tags : List(I64) }
M : { todos : List(Todo), count : I64 }
Over(b, a) : b, (a -> a) -> b
todos : Over(M, List(Todo))
todos = |m, f| { ..m, todos: f(m.todos) }
at : U64 -> Over(List(x), x)
at = |i| |xs, f| xs.update(i, f) ?? xs
tags : Over(Todo, List(I64))
tags = |t, f| { ..t, tags: f(t.tags) }
compose : Over(c, b), Over(b, a) -> Over(c, a)
compose = |outer, inner| |c, f| outer(c, |b| inner(b, f))
lift : Over(b, a), (a -> a) -> Box((b -> b))
lift = |l, h| Box.box(|b| l(b, h))
bump : List(I64) -> List(I64)
bump = |xs| xs.set(xs.len() % 100000, 7) ?? xs
main! = |_args| {
	h = lift(compose(compose(todos, at(3)), tags), bump)
	todo = { title: "t", tags: List.repeat(0, 100000) }
	var $b = Box.box({ todos: List.repeat(todo, 10), count: 0 })
	var $i = 0.U64
	while $i < 20000 {
		$b = Box.box((Box.unbox(h))(Box.unbox($b)))
		$i = $i + 1
	}
	echo!("${Box.unbox($b).todos.len().to_str()}\n")
	Ok({})
}
