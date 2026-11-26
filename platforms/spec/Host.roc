## The spec platform's host functions (host/main.zig).
Host :: [].{

	## Put a value in cell `slot` (the slot is empty).
	cell_put! : U32, Box(a) => {}

	## Take the value of cell `slot`; the slot is empty after it.
	cell_take! : U32 => Box(a)

	## Write `text` to standard output.
	print! : Str => {}

	## Command-line argument `i`, the first after the program name being 0.
	arg! : U32 => Str

	## The contents of the file at `path`. The host exits with status 2 when it cannot read it.
	read! : Str => Str
}
