## The plugin platform's host functions (host/main.zig): one protocol line in, one out,
## and the raw bytes that follow a line.
Host :: [].{

	## The next request line from boink, without its newline; "" at the end of the input.
	read_line! : {} => Str

	## Write `line` and a newline to boink.
	write_line! : Str => {}

	## The next bytes from boink, of this number. Fewer at the end of the input.
	read_bytes! : U64 => List(U8)

	## Write bytes to boink as they are.
	write_bytes! : List(U8) => {}
}
