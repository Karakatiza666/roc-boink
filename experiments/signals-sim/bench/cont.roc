M : { items : List(I64), count : I64 }

# Handlers stored as boxed continuations (like handler boxes in a retained tree).
handlers : List(Box((M -> M)))
handlers = [
	Box.box(|m| { ..m, items: m.items.set(m.count.rem_by(100000).to_u64_wrap(), 1) ?? m.items, count: m.count + 1 }),
	Box.box(|m| { ..m, count: m.count + 1 }),
]

main! = |_args| {
	var $b = Box.box({ items: List.repeat(0, 100000), count: 0 })
	var $i = 0.U64
	while $i < 20000 {
		h = handlers.get($i % 2) ?? Box.box(|m| m)
		$b = Box.box((Box.unbox(h))(Box.unbox($b)))
		$i = $i + 1
	}
	echo!("${Box.unbox($b).count.to_str()}\n")
	Ok({})
}
