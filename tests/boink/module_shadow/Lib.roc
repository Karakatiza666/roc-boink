Lib := [].{
	Color : [Adaptive({ light : U64, dark : U64 }), Plain(U64)]

	word : Lib.Color -> Str
	word = |c|
		match c {
			Adaptive(a) => a.light.to_str()
			Plain(n) => n.to_str()
		}
}
