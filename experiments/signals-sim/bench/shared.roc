# Same loop, but the previous model stays alive (like keeping an old snapshot to diff).
step : Box({ items : List(I64), count : I64 }), I64 -> Box({ items : List(I64), count : I64 })
step = |b, i| {
	m = Box.unbox(b)
	Box.box({ ..m, items: m.items.set(i.rem_by(100000).to_u64_wrap(), i) ?? m.items, count: m.count + 1 })
}

main! = |_args| {
	var $b = Box.box({ items: List.repeat(0, 100000), count: 0 })
	var $old = $b
	var $i = 0.I64
	while $i < 20000 {
		$old = $b
		$b = step($b, $i)
		$i = $i + 1
	}
	echo!("${Box.unbox($b).count.to_str()} ${Box.unbox($old).count.to_str()}\n")
	Ok({})
}
