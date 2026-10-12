# A modify lens (over), lifted into a boxed handler: the write stays in place.
M : { items : List(I64), count : I64 }
Lens(b, a) : { over : b, (a -> a) -> b }
items_lens : Lens(M, List(I64))
items_lens = { over: |m, f| { ..m, items: f(m.items) } }
lift : Lens(b, a), (a -> a) -> Box((b -> b))
lift = |l, h| Box.box(|b| (l.over)(b, h))
inner : List(I64) -> List(I64)
inner = |xs| xs.set(xs.len() % 100000, 7) ?? xs
main! = |_args| {
	h = lift(items_lens, inner)
	var $b = Box.box({ items: List.repeat(0, 100000), count: 0 })
	var $i = 0.U64
	while $i < 20000 {
		$b = Box.box((Box.unbox(h))(Box.unbox($b)))
		$i = $i + 1
	}
	echo!("${Box.unbox($b).items.len().to_str()}\n")
	Ok({})
}
