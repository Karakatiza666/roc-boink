## The plugin platform's host functions (host/main.zig): one protocol line in, one out.
Host :: [].{

	## The next request line from boink, without its newline; "" at the end of the input.
	read_line! : {} => Str

	## Write `line` and a newline to boink.
	write_line! : Str => {}
}
