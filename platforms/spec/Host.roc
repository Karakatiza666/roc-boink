## The spec platform's host functions (host/main.zig).
Host :: [].{

	## The slot of a cell, typed by the value it holds (Roc nightly-2026-12-24 and later need a typed
	## handle for a type variable in a hosted result).
	Slot(a) := [Slot(U32)]

	## Put a value in cell `slot` (the slot is empty).
	cell_put! : U32, Box(a) => {}

	## Take the value of cell `slot`; the slot is empty after it.
	cell_take! : Host.Slot(a) => Box(a)

	## Write `text` to standard output.
	print! : Str => {}

	## Command-line argument `i`, the first after the program name being 0.
	arg! : U32 => Str

	## The contents of the file at `path`. The host exits with status 2 when it cannot read it.
	read! : Str => Str
}
