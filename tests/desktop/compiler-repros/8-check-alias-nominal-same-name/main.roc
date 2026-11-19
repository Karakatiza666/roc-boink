Explorer : U64

Explorer := [].{
	one : U64
	one = 1
}

shown : U64
shown = Explorer.one

main! = |_args| {
	echo!(shown.to_str())
	Ok({})
}
