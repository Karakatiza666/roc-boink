M : { items : List(I64), count : I64 }

# A handler closure that captures the model it was rendered from (an anti-pattern).
render_handler : M -> Box((M -> M))
render_handler = |rendered| Box.box(|m| { ..m, items: m.items.set(m.count.rem_by(100000).to_u64_wrap(), rendered.count) ?? m.items, count: m.count + 1 })

main! = |_args| {
	var $b = Box.box({ items: List.repeat(0, 100000), count: 0 })
	var $i = 0.U64
	while $i < 20000 {
		m = Box.unbox($b)
		h = render_handler(m)
		$b = Box.box((Box.unbox(h))(m))
		$i = $i + 1
	}
	echo!("${Box.unbox($b).count.to_str()}\n")
	Ok({})
}
