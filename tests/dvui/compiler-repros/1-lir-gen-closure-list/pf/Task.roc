import Host

Task :: [].{
	Io : (U64 => U64)

	## Calls `io!`, then hands `child!` (boxed, with `io!`) to the host.
	spawn! : Task.Io, (Task.Io => a) => U64
	spawn! = |io!, child!| {
		_ = io!(0)
		Host.spawn!(Box.box(|{}| child!(io!)))
	}
}
