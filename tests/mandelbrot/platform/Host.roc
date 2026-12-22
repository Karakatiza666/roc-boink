## The host functions of platforms/spec/host that the CPU fake of a GPU uses.
Host :: [].{

	## Command-line argument `i`, the first after the program name being 0.
	arg! : U32 => Str

	## Put a value in cell `slot` (the slot is empty).
	cell_put! : U32, Box(a) => {}

	## Take the value of cell `slot`; the slot is empty after it.
	cell_take! : U32 => Box(a)

	## Write `text` to standard output.
	print! : Str => {}
}
