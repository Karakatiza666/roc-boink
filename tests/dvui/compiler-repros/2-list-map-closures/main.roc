main! = |_args| {
	n = 1
	got = [|c| c + n].map(|ch| ch(1))
	echo!(Str.inspect(got))
	Ok({})
}
