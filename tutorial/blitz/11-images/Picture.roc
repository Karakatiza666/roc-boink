# A picture of the program: `Desktop.add_assets!` takes any type with `name` and `bytes`.
Picture :: { label : Str, data : List(U8) }.{
	new : Str, List(U8) -> Picture
	new = |label, data| { label, data }

	name : Picture -> Str
	name = |p| p.label

	bytes : Picture -> List(U8)
	bytes = |p| p.data
}
