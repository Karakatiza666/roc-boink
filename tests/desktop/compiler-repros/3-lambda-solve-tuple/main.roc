pair : U64, ({} -> {}) -> (U64, U64)
pair = |n, f|
	if n == 0 {
		_ = f({})
		(0, 0)
	} else {
		(n, n)
	}

task : U64 -> (Str -> Str)
task = |x| {
	got = pair(x, |{}| {})
	|_| got.0.to_str()
}

main! = |args| {
	h = if args.len() == 9 |a| task(a) else |a| task(a + 1)
	echo!(h(0)("x"))
	Ok({})
}
