S := { a : U32 ?? 0 }.{
	is_eq : _
}

value : S
value = { a: 0 }

main! = |_args| {
	echo!(if value == {} "equal\n" else "different\n")
	Ok({})
}

expect value == {}
