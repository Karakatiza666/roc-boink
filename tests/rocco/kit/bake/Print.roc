import kit.CovePacks

## The files of the packs, one line of output for each.
Print :: [].{}

hex : List(U8) -> Str
hex = |bytes| {
	digit = |n| if (n < 10) 48 + n else 87 + n
	Str.from_utf8_lossy(bytes.fold(List.with_capacity(2 * bytes.len()), |out, b| out.append(digit(b // 16)).append(digit(b % 16))))
}

expect {
	cove = CovePacks.cove?
	later = CovePacks.later?
	index = CovePacks.index?
	for file in cove.files.concat(later.files) {
		dbg "PACK ${file.path} ${hex(file.bytes)}"
	}
	dbg "PACK packs.index ${hex(index)}"
	dbg "IDS ${cove.entry.ids.to_str()} ${later.entry.ids.to_str()}"
	cove.warnings == [] and cove.names.map(|n| n.name) == ["coin", "pling", "wind"]
}
