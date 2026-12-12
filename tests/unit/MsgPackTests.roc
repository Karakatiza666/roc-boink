import core.MsgPack

## `MsgPack` (packages/core/MsgPack.roc): the MessagePack spec vectors of its table, the integer
## widths, one round trip per shape, evolution (added, removed, reordered, unknown fields) and
## the errors of a reader.
MsgPackTests :: [].{}

# ------------------------------------------------------------------ spec vectors

expect MsgPack.encode(1.U8) == [0x01]

expect MsgPack.encode(-1.I64) == [0xFF]

expect MsgPack.encode(300.U16) == [0xCD, 0x01, 0x2C]

expect MsgPack.encode({ n: 5.U8 }) == [0x81, 0xA1, 0x6E, 0x05]

expect {
	v : [Idle, Run(U64)]
	v = Run(3)
	MsgPack.encode(v) == [0x92, 0xA3, 0x52, 0x75, 0x6E, 0x03]
}

# A string is a fixstr up to 31 bytes, then `str 8`, `str 16`; a list an array.
expect MsgPack.encode("hé") == [0xA3, 0x68, 0xC3, 0xA9]

expect MsgPack.encode(Str.from_utf8_lossy(List.repeat('a', 31))).first() == Ok(0xBF)

expect MsgPack.encode(Str.from_utf8_lossy(List.repeat('a', 32))).sublist({ start: 0, len: 2 }) == [0xD9, 32]

expect MsgPack.encode(Str.from_utf8_lossy(List.repeat('a', 300))).sublist({ start: 0, len: 3 }) == [0xDA, 0x01, 0x2C]

expect MsgPack.encode([1.U8, 2]) == [0x92, 1, 2]

expect MsgPack.encode(List.repeat(0.U8, 16)).sublist({ start: 0, len: 3 }) == [0xDC, 0x00, 0x10]

expect MsgPack.encode(Bool.True) == [0xC3] and MsgPack.encode(Bool.False) == [0xC2]

# A tuple is an array; Dec is bin 8 of its I128 attos (little-endian); F64 is float 64.
expect MsgPack.encode((1.U8, 2.U16)) == [0x92, 1, 2]

expect MsgPack.encode(1.5.Dec) == [0xC4, 16, 0, 0, 0x16, 0x7B, 0x0D, 0x12, 0xD1, 0x14, 0, 0, 0, 0, 0, 0, 0, 0]

expect MsgPack.encode(1.0.F64) == [0xCB, 0x3F, 0xF0, 0, 0, 0, 0, 0, 0]

expect MsgPack.encode(1.0.F32) == [0xCA, 0x3F, 0x80, 0, 0]

# ------------------------------------------------------------------ integer widths

# The shortest form: positive fixint, uint 8, 16, 32, 64; negative fixint, int 8, 16, 32, 64.
expect MsgPack.encode(127.U64) == [0x7F] and MsgPack.encode(128.U64) == [0xCC, 0x80] and MsgPack.encode(255.U64) == [0xCC, 0xFF]

expect MsgPack.encode(256.U64) == [0xCD, 1, 0] and MsgPack.encode(65535.U64) == [0xCD, 0xFF, 0xFF]

expect MsgPack.encode(65536.U64) == [0xCE, 0, 1, 0, 0] and MsgPack.encode(4294967295.U64) == [0xCE, 0xFF, 0xFF, 0xFF, 0xFF]

# Above 2^32 is a `uint 64`: a width too small would drop the high bytes.
expect MsgPack.encode(4294967296.U64) == [0xCF, 0, 0, 0, 1, 0, 0, 0, 0]

expect MsgPack.encode(U64.highest) == [0xCF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]

expect MsgPack.encode(-32.I64) == [0xE0] and MsgPack.encode(-33.I64) == [0xD0, 0xDF] and MsgPack.encode(-128.I64) == [0xD0, 0x80]

expect MsgPack.encode(-129.I64) == [0xD1, 0xFF, 0x7F] and MsgPack.encode(-32768.I64) == [0xD1, 0x80, 0x00]

expect MsgPack.encode(-32769.I64) == [0xD2, 0xFF, 0xFF, 0x7F, 0xFF] and MsgPack.encode(-2147483648.I64) == [0xD2, 0x80, 0, 0, 0]

expect MsgPack.encode(-2147483649.I64) == [0xD3, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 0xFF, 0xFF]

expect MsgPack.encode(-123456789012.I64) == [0xD3, 0xFF, 0xFF, 0xFF, 0xE3, 0x41, 0x66, 0xE5, 0xEC]

expect MsgPack.encode(I64.lowest) == [0xD3, 0x80, 0, 0, 0, 0, 0, 0, 0]

# A non-negative signed number is written as unsigned.
expect MsgPack.encode(5.I8) == [0x05] and MsgPack.encode(200.I16) == [0xCC, 200] and MsgPack.encode(I64.highest).first() == Ok(0xCF)

# A reader takes any width that holds the value, and refuses one that does not fit its type.
expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse([0xCF, 0, 0, 0, 0, 0, 0, 0, 5])
	r == Ok(5)
}

expect {
	r : Try(I16, MsgPack.Err)
	r = MsgPack.parse([0xD3, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE])
	r == Ok(-2)
}

expect {
	r : Try(I64, MsgPack.Err)
	r = MsgPack.parse([0xCC, 7])
	r == Ok(7)
}

expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse([0xCD, 0x01, 0x2C])
	r == Err(InvalidMsgPack(0))
}

expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse([0xFF])
	r == Err(InvalidMsgPack(0))
}

expect {
	r : Try(I8, MsgPack.Err)
	r = MsgPack.parse([0xCC, 200])
	r == Err(InvalidMsgPack(0))
}

# A `uint 64` above I64.highest is not an I64.
expect {
	r : Try(I64, MsgPack.Err)
	r = MsgPack.parse([0xCF, 0x80, 0, 0, 0, 0, 0, 0, 0])
	r == Err(InvalidMsgPack(0))
}

# 64-bit numbers stay exact above 2^53.
expect {
	r : Try(U64, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(9007199254740993.U64))
	r == Ok(9007199254740993)
}

expect {
	r : Try(I64, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(-9007199254740993.I64))
	r == Ok(-9007199254740993)
}

# ------------------------------------------------------------------ round trips

round : a -> Bool where [a.MsgPack.Encodable([]), a.MsgPack.Parseable(MsgPack.Err), a.is_eq : a, a -> Bool]
round = |v| {
	back : Try(a, MsgPack.Err)
	back = MsgPack.parse(MsgPack.encode(v))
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
	back : Try(F64, MsgPack.Err)
	back = MsgPack.parse(MsgPack.encode(F64.nan))
	match back {
		Ok(n) => n != n
		Err(_) => Bool.False
	}
}

expect {
	back : Try(F64, MsgPack.Err)
	back = MsgPack.parse(MsgPack.encode(F64.infinity))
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
old = |a, c| MsgPack.encode({ a, c })

# A field the reader's type lacks is skipped, whatever it holds.
expect {
	r : Try({ a : U8 }, MsgPack.Err)
	r = MsgPack.parse(old(4, "skipped"))
	r == Ok({ a: 4 })
}

# A field after the skipped one is still read, so the skip is exactly the field's bytes.
expect {
	r : Try({ c : Str }, MsgPack.Err)
	r = MsgPack.parse(old(4, "kept"))
	r == Ok({ c: "kept" })
}

expect {
	r : Try({ a : U8, z : Dict(Str, U8), c : Str }, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode({ a: 4.U8, z: Dict.from_list([("k", 9.U8)]), c: "kept" }))
	match r {
		Ok({ a, z, c }) => a == 4 and z.to_list() == [("k", 9)] and c == "kept"
		Err(_) => Bool.False
	}
}

# An unknown field of every shape: nil, float 64, fixext 4, bin 8, a map of an array, then the
# field `a`. The walk must end exactly after its last byte.
expect {
	bytes = [0x82, 0xA1, 0x7A, 0x95, 0xC0, 0xCB, 0, 0, 0, 0, 0, 0, 0, 0, 0xD6, 9, 1, 2, 3, 4, 0xC4, 2, 7, 7, 0x81, 0xA1, 0x6B, 0x91, 0xC3, 0xA1, 0x61, 4]
	r : Try({ a : U8 }, MsgPack.Err)
	r = MsgPack.parse(bytes)
	r == Ok({ a: 4 })
}

# Unknown fields with the rest of the headers: ext 8, str 8, array 16, map 16, uint 8 to 64,
# int 8 and int 64.
expect {
	bytes = [
		0x8B,
		0xA1,
		0x62,
		0xC7,
		2,
		5,
		1,
		1,
		0xA1,
		0x63,
		0xD9,
		1,
		0x78,
		0xA1,
		0x64,
		0xDC,
		0,
		1,
		0xC0,
		0xA1,
		0x65,
		0xDE,
		0,
		1,
		0xA1,
		0x6B,
		0xC2,
		0xA1,
		0x66,
		0xCC,
		1,
		0xA1,
		0x67,
		0xCD,
		1,
		2,
		0xA1,
		0x68,
		0xCE,
		1,
		2,
		3,
		4,
		0xA1,
		0x69,
		0xCF,
		1,
		2,
		3,
		4,
		5,
		6,
		7,
		8,
		0xA1,
		0x6A,
		0xD0,
		1,
		0xA1,
		0x6C,
		0xD3,
		1,
		2,
		3,
		4,
		5,
		6,
		7,
		8,
		0xA1,
		0x61,
		9,
	]
	r : Try({ a : U8 }, MsgPack.Err)
	r = MsgPack.parse(bytes)
	r == Ok({ a: 9 })
}

# A required field that is absent.
expect {
	r : Try({ a : U8, b : U8 }, MsgPack.Err)
	r = MsgPack.parse(old(4, "x"))
	r == Err(MissingField)
}

# An optional field that is absent.
expect {
	r : Try({ a : U8, b : Try(U8, [Missing]) }, MsgPack.Err)
	r = MsgPack.parse(old(4, "x"))
	r == Ok({ a: 4, b: Err(Missing) })
}

# Fields in any order: `c` then `a`.
expect {
	bytes = [0x82, 0xA1, 0x63, 0xA1, 0x78, 0xA1, 0x61, 7]
	r : Try(Old, MsgPack.Err)
	r = MsgPack.parse(bytes)
	r == Ok({ a: 7, c: "x" })
}

# A tag the reader's type lacks.
expect {
	r : Try([Idle], MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(Run(3.U64)))
	r.is_err()
}

# ------------------------------------------------------------------ errors

expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse([])
	r == Err(InvalidMsgPack(0))
}

# Truncated: a number, a string, a record.
expect {
	r : Try(I64, MsgPack.Err)
	r = MsgPack.parse([0xD3, 1, 2, 3, 4, 5, 6, 7])
	r == Err(InvalidMsgPack(1))
}

expect {
	r : Try(Str, MsgPack.Err)
	r = MsgPack.parse([0xA5, 0x61, 0x62])
	r.is_err()
}

expect {
	bytes = old(4, "xyz")
	cut = bytes.sublist({ start: 0, len: bytes.len() - 1 })
	r : Try(Old, MsgPack.Err)
	r = MsgPack.parse(cut)
	r.is_err()
}

# A skipped field that runs past the end: a str 8 of 9 bytes with 1 left.
expect {
	r : Try({ a : U8 }, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xA1, 0x61, 1, 0xA1, 0x63, 0xD9, 9, 1])
	r.is_err()
}

# A bad Bool byte, and a number where a string is.
expect {
	r : Try(Bool, MsgPack.Err)
	r = MsgPack.parse([0x02])
	r == Err(InvalidMsgPack(0))
}

expect {
	r : Try(Str, MsgPack.Err)
	r = MsgPack.parse([0x05])
	r == Err(InvalidMsgPack(0))
}

# A float is not an integer, and an integer is not a float.
expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(1.0.F64))
	r.is_err()
}

expect {
	r : Try(F64, MsgPack.Err)
	r = MsgPack.parse([0x01])
	r.is_err()
}

# Bytes that are not UTF-8.
expect {
	r : Try(Str, MsgPack.Err)
	r = MsgPack.parse([0xA2, 0xFF, 0xFE])
	r.is_err()
}

# A tuple of the wrong length.
expect {
	r : Try((U8, U8), MsgPack.Err)
	r = MsgPack.parse([0x93, 1, 2, 3])
	r.is_err()
}

# A count larger than the bytes left asks for no memory: an array 32, a map 32, and an unknown
# field that claims 2^32 - 1 items.
expect {
	r : Try(List(U8), MsgPack.Err)
	r = MsgPack.parse([0xDD, 0x7F, 0xFF, 0xFF, 0xFF, 1, 2])
	r.is_err()
}

expect {
	r : Try(Dict(U8, U8), MsgPack.Err)
	r = MsgPack.parse([0xDF, 0x7F, 0xFF, 0xFF, 0xFF, 1, 2])
	r.is_err()
}

expect {
	r : Try({ a : U8 }, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xA1, 0x63, 0xDD, 0xFF, 0xFF, 0xFF, 0xFF, 0xA1, 0x61, 1])
	r.is_err()
}

# Trailing bytes.
expect {
	r : Try(U8, MsgPack.Err)
	r = MsgPack.parse([5, 6])
	r == Err(InvalidMsgPack(1))
}

# The position in the error.
expect {
	r : Try((U8, Bool), MsgPack.Err)
	r = MsgPack.parse([0x92, 5, 9])
	r == Err(InvalidMsgPack(2))
}
