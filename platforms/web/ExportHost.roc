## The host functions of the export platform (export.roc): one line in, one line out. The host
## is the plugin platform's (platforms/plugin/host/main.zig, platforms/web/host/export.zig).
ExportHost :: [].{

	## The next request line, without its newline; "" at the end of the input.
	read_line! : {} => Str

	## Write `line` and a newline to standard output.
	write_line! : Str => {}
}
