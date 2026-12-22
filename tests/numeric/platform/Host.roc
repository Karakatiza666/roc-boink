## The two host functions of platforms/spec/host that the timing platform uses.
Host :: [].{

	## Command-line argument `i`, the first after the program name being 0.
	arg! : U32 => Str

	## Write `text` to standard output.
	print! : Str => {}
}
