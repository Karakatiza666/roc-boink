# A get/set lens, lifted into a boxed handler: the get keeps a second reference, so every write copies.
M : { items : List(I64), count : I64 }
Lens(b, a) : { get : b -> a, set : a, b -> b }
items_lens : Lens(M, List(I64))
items_lens = { get: |m| m.items, set: |x, m| { ..m, items: x } }
lift : Lens(b, a), (a -> a) -> Box((b -> b))
lift = |l, h| Box.box(|b| (l.set)(h((l.get)(b)), b))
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
