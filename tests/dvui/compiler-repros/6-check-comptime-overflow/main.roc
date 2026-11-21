import Big

main! = |args| {
	r = if args.len() == 2 0 else Big.big(100_000_000, 7)
	echo!(r.to_str())
	Ok({})
}
