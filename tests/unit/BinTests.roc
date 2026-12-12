import core.Bin

## `Bin` (packages/core/Bin.roc): the spec vectors of its table, one round trip per shape, and
## the errors of a reader.
BinTests :: [].{}

# ------------------------------------------------------------------ spec vectors

expect Bin.encode(-1.I64) == [0xB1, 255, 255, 255, 255, 255, 255, 255, 255]

expect Bin.encode({ n: 5.U8 }) == [0xB1, 1, 1, 0x6E, 1, 5]

expect {
	v : [Idle, Run(U64)]
	v = Run(3)
	Bin.encode(v) == [0xB1, 3, 0x52, 0x75, 0x6E, 3, 0, 0, 0, 0, 0, 0, 0]
}

# A string is its varint length, then UTF-8; a list its varint count, then the items.
expect Bin.encode("hé") == [0xB1, 3, 0x68, 0xC3, 0xA9]

expect Bin.encode([1.U8, 2]) == [0xB1, 2, 1, 2]

expect Bin.encode(Bool.True) == [0xB1, 1]

# A tuple has no count; Dec is its I128 attos; F64 its IEEE bits.
expect Bin.encode((1.U8, 2.U16)) == [0xB1, 1, 2, 0]

expect Bin.encode(1.5.Dec) == [0xB1, 0, 0, 0x16, 0x7B, 0x0D, 0x12, 0xD1, 0x14, 0, 0, 0, 0, 0, 0, 0, 0]

expect Bin.encode(1.0.F64) == [0xB1, 0, 0, 0, 0, 0, 0, 0xF0, 0x3F]

# A length of 300 is a two-byte varint.
expect {
	text = Str.from_utf8_lossy(List.repeat('a', 300))
	Bin.encode(text).sublist({ start: 0, len: 3 }) == [0xB1, 0xAC, 0x02]
}

# ------------------------------------------------------------------ round trips

round : a -> Bool where [a.Bin.Encodable([]), a.Bin.Parseable(Bin.Err), a.is_eq : a, a -> Bool]
round = |v| {
	back : Try(a, Bin.Err)
	back = Bin.parse(Bin.encode(v))
	back == Ok(v)
}

expect round(0.U8) and round(255.U8) and round(-128.I8) and round(127.I8)

expect round(65535.U16) and round(-32768.I16) and round(4000000000.U32) and round(-2000000000.I32)

expect round(U64.highest) and round(I64.lowest) and round(I64.highest) and round(0.U64)

expect round(U128.highest) and round(I128.lowest) and round(I128.highest) and round(-5.I128)

expect round(0.0.Dec) and round(-1234.5678.Dec) and round(Dec.highest) and round(Dec.lowest)

expect round(1.5.F64) and round(-0.0.F64) and round(F64.highest) and round(2.5.F32) and round(F32.lowest)

expect round(Bool.True) and round(Bool.False) and round("") and round("héllo wörld, 日本語")

expect round([1, -2, 3.I64]) and round(List.repeat(0.U8, 0))

expect round([[1.U8], [], [2, 3]]) and round(["a", "", "bc"])

expect round((1.U8, "x", [Bool.True]))

expect round({ a: 1.U8, b: "x", c: [2.I64] }) and round({})

Tags : [Idle, Run(U64), Pair(Str, I8), Wrapped({ n : U8 })]

tags : List(Tags)
tags = [Idle, Run(3), Pair("p", -1), Wrapped({ n: 7 })]

expect tags.all(round)

expect round(Set.from_list([3.U8, 1, 2])) and round(Set.empty().insert("a"))

expect round(Dict.from_list([("a", 1.U64), ("b", 2)])) and round(Dict.empty().insert(-3.I64, "x"))

expect round(Dict.from_list([(1.U8, ["a"]), (2, [])]))

expect {
	back : Try(F64, Bin.Err)
	back = Bin.parse(Bin.encode(F64.nan))
	match back {
		Ok(n) => n != n
		Err(_) => Bool.False
	}
}

expect {
	back : Try(F64, Bin.Err)
	back = Bin.parse(Bin.encode(F64.infinity))
	back == Ok(F64.infinity)
}

# The 4-field record of the size probes.
Rec : { laps : List(I64), name : Str, mode : [Idle, Run(U64)], on : Bool }

expect {
	v : Rec
	v = { laps: [1, -2], name: "a", mode: Run(3), on: Bool.True }
	round(v)
}

# ------------------------------------------------------------------ evolution

Old : { a : U8, c : Str }

old : U8, Str -> List(U8)
old = |a, c| Bin.encode({ a, c })

# A field the reader's type lacks is skipped by its length, whatever it holds.
expect {
	r : Try({ a : U8 }, Bin.Err)
	r = Bin.parse(old(4, "skipped"))
	r == Ok({ a: 4 })
}

# A field after the skipped one is still read, so the skip is exactly the field's length.
expect {
	r : Try({ c : Str }, Bin.Err)
	r = Bin.parse(old(4, "kept"))
	r == Ok({ c: "kept" })
}

expect {
	r : Try({ a : U8, z : Dict(Str, U8), c : Str }, Bin.Err)
	r = Bin.parse(Bin.encode({ a: 4.U8, z: Dict.from_list([("k", 9.U8)]), c: "kept" }))
	match r {
		Ok({ a, z, c }) => a == 4 and z.to_list() == [("k", 9)] and c == "kept"
		Err(_) => Bool.False
	}
}

# A required field that is absent.
expect {
	r : Try({ a : U8, b : U8 }, Bin.Err)
	r = Bin.parse(old(4, "x"))
	r == Err(MissingField("b"))
}

# An optional field that is absent.
expect {
	r : Try({ a : U8, b : Try(U8, [Missing]) }, Bin.Err)
	r = Bin.parse(old(4, "x"))
	r == Ok({ a: 4, b: Err(Missing) })
}

# Fields in any order: `c` then `a`.
expect {
	bytes = [0xB1, 2, 1, 0x63, 2, 1, 0x78, 1, 0x61, 1, 7]
	r : Try(Old, Bin.Err)
	r = Bin.parse(bytes)
	r == Ok({ a: 7, c: "x" })
}

# A tag the reader's type lacks.
expect {
	r : Try([Idle], Bin.Err)
	r = Bin.parse(Bin.encode(Run(3.U64)))
	r.is_err()
}

# ------------------------------------------------------------------ errors

# No header, an empty input, a wrong version.
expect {
	r : Try(U8, Bin.Err)
	r = Bin.parse([5])
	r == Err(InvalidBin(0))
}

expect {
	r : Try(U8, Bin.Err)
	r = Bin.parse([])
	r == Err(InvalidBin(0))
}

expect {
	r : Try(U8, Bin.Err)
	r = Bin.parse([0xB2, 5])
	r == Err(InvalidBin(0))
}

# Truncated: a number, a string, a record.
expect {
	r : Try(I64, Bin.Err)
	r = Bin.parse([0xB1, 1, 2, 3, 4, 5, 6, 7])
	r == Err(InvalidBin(1))
}

expect {
	r : Try(Str, Bin.Err)
	r = Bin.parse([0xB1, 5, 0x61, 0x62])
	r.is_err()
}

expect {
	bytes = old(4, "xyz")
	cut = bytes.sublist({ start: 0, len: bytes.len() - 1 })
	r : Try(Old, Bin.Err)
	r = Bin.parse(cut)
	r.is_err()
}

# A skipped field whose length runs past the end.
expect {
	r : Try({ a : U8 }, Bin.Err)
	r = Bin.parse([0xB1, 2, 1, 0x61, 1, 4, 1, 0x63, 9, 1])
	r.is_err()
}

# A bad Bool byte.
expect {
	r : Try(Bool, Bin.Err)
	r = Bin.parse([0xB1, 2])
	r == Err(InvalidBin(1))
}

# Bytes that are not UTF-8.
expect {
	r : Try(Str, Bin.Err)
	r = Bin.parse([0xB1, 2, 0xFF, 0xFE])
	r.is_err()
}

# A varint longer than 10 bytes, a varint with a padding byte (not the shortest form), a tenth
# byte that overflows 64 bits.
expect {
	r : Try(List(U8), Bin.Err)
	r = Bin.parse([0xB1, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00])
	r.is_err()
}

expect {
	r : Try(Str, Bin.Err)
	r = Bin.parse([0xB1, 0x81, 0x00, 0x61])
	r.is_err()
}

expect {
	r : Try(Str, Bin.Err)
	r = Bin.parse([0xB1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x02])
	r.is_err()
}

# Without the limit these would wrap to the count 1 and read `[7]`: eleven bytes, and a tenth
# byte of 2 (bit 64).
expect {
	r : Try(List(U8), Bin.Err)
	r = Bin.parse([0xB1, 0x81, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00, 7])
	r.is_err()
}

expect {
	r : Try(List(U8), Bin.Err)
	r = Bin.parse([0xB1, 0x81, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02, 7])
	r.is_err()
}

# The longest varint (2^64 - 1) is read as a length, and then refused as longer than the input.
expect {
	r : Try(Str, Bin.Err)
	r = Bin.parse([0xB1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01])
	r.is_err()
}

# A count larger than the bytes left asks for no memory: a list, a set and a dict of 2^40.
expect {
	r : Try(List(U8), Bin.Err)
	r = Bin.parse([0xB1, 0x80, 0x80, 0x80, 0x80, 0x80, 0x20, 1, 2])
	r.is_err()
}

expect {
	r : Try(Dict(U8, U8), Bin.Err)
	r = Bin.parse([0xB1, 5, 1, 2])
	r.is_err()
}

# Trailing bytes.
expect {
	r : Try(U8, Bin.Err)
	r = Bin.parse([0xB1, 5, 6])
	r == Err(InvalidBin(2))
}

# The position in the error.
expect {
	r : Try((U8, Bool), Bin.Err)
	r = Bin.parse([0xB1, 5, 9])
	r == Err(InvalidBin(2))
}
