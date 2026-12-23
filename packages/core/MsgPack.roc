## `MsgPack`: MessagePack (the public binary format, https://msgpack.org) on the compiler's
## codec protocol (`encoder_for`, `parser_for`), so every record, tuple, tag union, list, set,
## `Dict` and number gets it with no code, as with `Json`. The bytes are plain MessagePack, with
## no header or version byte: any MessagePack reader can read them.
##
## The reader's type gives the shape. Records and tags carry names, so values survive added,
## removed and reordered fields and tags.
##
## | Shape | Bytes |
## |---|---|
## | `U8` to `U64`, non-negative `I8` to `I64` | the shortest of positive fixint, `uint 8/16/32/64` |
## | negative `I8` to `I64` | the shortest of negative fixint, `int 8/16/32/64` (any width is read) |
## | `U128`, `I128`, `Dec` | `bin 8` of 16 little-endian bytes (`Dec` as its `I128` attos) |
## | `F32`, `F64` | `float 32`, `float 64` |
## | `Bool` | `true` (`0xC3`), `false` (`0xC2`) |
## | `Str` | `str` (fixstr, `str 8/16/32`), UTF-8 (checked on read) |
## | `List`, `Set`, tuple | `array` of the items (a tuple's length must match its type) |
## | record | `map` from field name (`Str`) to value. Any order is read; a field the type lacks is skipped by walking its bytes; a missing `?:` or `Try(_, [Missing])` field is absent; a missing required field is `MissingField` |
## | tag union | `array`: the tag name (`Str`), then its payloads |
## | `Dict` | `map`, each key by its own encoding |
##
## `MsgPack.encode(-1.I64)` is `[0xFF]`; `{ n: 5.U8 }` is `81 A1 6E 05`; `300.U16` is
## `CD 01 2C`; `Run(3.U64)` is `92 A3 52 75 6E 03`. A number is read at any width that holds it
## (a `U32` 5 sent as `uint 64` reads) and refused when it does not fit the type, so an `I64` or
## `U64` above 2^53 is exact. A count (array, map) larger than the bytes left is
## `InvalidMsgPack`, so a corrupt count cannot ask for memory the input does not hold. Trailing
## bytes are invalid. No version byte is written: a value's version is its key name or
## `Codec.or_older`.
##
## ```roc
## bytes = MsgPack.encode(laps)
## laps2 : Try(List(I64), _)
## laps2 = MsgPack.parse(bytes)
## ```
MsgPack := { bytes : List(U8), old : Bool }.{

	## `InvalidMsgPack(at)`: the bytes are not a value of the type, `at` the byte position.
	## `MissingField`: a record field the type requires is absent (the protocol gives the hook
	## only the name, which the error does not keep: a `Str` here costs 2.4 KB at 15 types).
	Err : [InvalidMsgPack(U64), MissingField]

	a.Encodable(err) :
		where [
			a.encoder_for : MsgPack -> (a, List(U8) -> Try(List(U8), err)),
		]

	a.Parseable(errs) :
		where [
			a.parser_for : MsgPack -> (U64 -> Try({ value : a, rest : U64 }, errs)),
		]

	## The bytes of `value`. A value of any type with no function in it has an encoding, and
	## `MsgPack` never fails to write one.
	encode : a -> List(U8) where [a.Encodable([])]
	encode = |value| {
		Shape : a
		enc = Shape.encoder_for(MsgPack.{ bytes: [], old: Bool.False })
		match enc(value, []) {
			Ok(out) => out
		}
	}

	## The bytes that 0.0.7 wrote for `value`: each record header has the declared field count.
	encode_old : a -> List(U8) where [a.Encodable([])]
	encode_old = |value| {
		Shape : a
		enc = Shape.encoder_for(MsgPack.{ bytes: [], old: Bool.True })
		# The first byte 0xC1 (never used in MessagePack) tells encode_record to write the 0.0.7 header.
		match enc(value, [0xc1]) {
			Ok(out) => out.drop_first(1)
		}
	}

	## The value in `bytes`: one value of the type, then no more bytes. The bytes that boink 0.0.7
	## wrote for a record with an absent field (a header that counts the absent fields too) are
	## also read.
	parse : List(U8) -> Try(a, MsgPack.Err) where [a.Parseable(MsgPack.Err), a.Encodable([])]
	parse = |bytes|
		match read(bytes, Bool.False) {
			Ok(v) => Ok(v)
			Err(e) =>
				match read(bytes, Bool.True) {
					# Only a value that 0.0.7 wrote as exactly these bytes.
					Ok(v) => if (encode_old(v) == bytes) Ok(v) else Err(e)
					Err(_) => Err(e)
				}
		}

	read : List(U8), Bool -> Try(a, MsgPack.Err) where [a.Parseable(MsgPack.Err)]
	read = |bytes, old| {
		Shape : a
		p = Shape.parser_for(MsgPack.{ bytes, old })
		r = p(0)?
		if (r.rest == bytes.len()) Ok(r.value) else Err(InvalidMsgPack(r.rest))
	}

	rename_field : MsgPack, Str -> Str
	rename_field = |_, name| name

	missing_field : MsgPack, Str -> MsgPack.Err
	missing_field = |_, _name| MissingField

	invalid_value : MsgPack, U64 -> MsgPack.Err
	invalid_value = |_, at| InvalidMsgPack(at)

	# ---------------------------------------------------------------- bytes

	be_out : List(U8), U64, U64 -> List(U8)
	be_out = |out, n, width| {
		var $o = out
		var $i = width
		while $i > 0 {
			$i = $i - 1
			$o = $o.append(n.shr_zf_wrap(($i * 8).to_u8_wrap()).to_u8_wrap())
		}
		$o
	}

	be_in : List(U8), U64, U64 -> Try(U64, MsgPack.Err)
	be_in = |bytes, at, width| {
		if at + width > bytes.len() {
			return Err(InvalidMsgPack(at))
		}
		var $v = 0.U64
		for i in 0.U64..<width {
			b = bytes.get(at + i) ?? 0
			$v = $v.shl_wrap(8).bitwise_or(b.to_u64())
		}
		Ok($v)
	}

	byte_at : List(U8), U64 -> Try(U8, MsgPack.Err)
	byte_at = |bytes, at| bytes.get(at).map_err(|_| InvalidMsgPack(at))

	uint_out : List(U8), U64 -> List(U8)
	uint_out = |out, n|
		if n < 0x80 {
			out.append(n.to_u8_wrap())
		} else if n < 0x100 {
			out.append(0xcc).append(n.to_u8_wrap())
		} else if n < 0x10000 {
			be_out(out.append(0xcd), n, 2)
		} else if n < 0x100000000 {
			be_out(out.append(0xce), n, 4)
		} else {
			be_out(out.append(0xcf), n, 8)
		}

	sint_out : List(U8), I64 -> List(U8)
	sint_out = |out, n|
		if n >= 0 {
			uint_out(out, n.to_u64_wrap())
		} else if n >= -32 {
			out.append(n.to_u8_wrap())
		} else if n >= -128 {
			out.append(0xd0).append(n.to_u8_wrap())
		} else if n >= -32768 {
			be_out(out.append(0xd1), n.to_u64_wrap(), 2)
		} else if n >= -2147483648 {
			be_out(out.append(0xd2), n.to_u64_wrap(), 4)
		} else {
			be_out(out.append(0xd3), n.to_u64_wrap(), 8)
		}

	## Any msgpack integer: its value (an I64's bits when `neg`) and where it ends.
	int_in : List(U8), U64 -> Try({ value : U64, neg : Bool, rest : U64 }, MsgPack.Err)
	int_in = |bytes, at| {
		b = byte_at(bytes, at)?
		if b < 0x80 {
			Ok({ value: b.to_u64(), neg: Bool.False, rest: at + 1 })
		} else if b >= 0xe0 {
			Ok({ value: b.to_i8_wrap().to_i64().to_u64_wrap(), neg: Bool.True, rest: at + 1 })
		} else if b >= 0xcc and b <= 0xcf {
			w = (1.U64).shl_wrap((b - 0xcc))
			v = be_in(bytes, at + 1, w)?
			Ok({ value: v, neg: Bool.False, rest: at + 1 + w })
		} else if b >= 0xd0 and b <= 0xd3 {
			w = (1.U64).shl_wrap((b - 0xd0))
			raw = be_in(bytes, at + 1, w)?
			shift = (64 - w * 8).to_u8_wrap()
			v = raw.shl_wrap(shift).to_i64_wrap().shr_wrap(shift)
			Ok({ value: v.to_u64_wrap(), neg: v < 0, rest: at + 1 + w })
		} else {
			Err(InvalidMsgPack(at))
		}
	}

	unsigned_in : List(U8), U64, U64 -> Try({ value : U64, rest : U64 }, MsgPack.Err)
	unsigned_in = |bytes, at, max| {
		r = int_in(bytes, at)?
		if r.neg or r.value > max {
			return Err(InvalidMsgPack(at))
		}
		Ok({ value: r.value, rest: r.rest })
	}

	signed_in : List(U8), U64, I64, I64 -> Try({ value : I64, rest : U64 }, MsgPack.Err)
	signed_in = |bytes, at, min, max| {
		r = int_in(bytes, at)?
		if !r.neg and r.value > max.to_u64_wrap() {
			return Err(InvalidMsgPack(at))
		}
		v = r.value.to_i64_wrap()
		if v < min or v > max {
			return Err(InvalidMsgPack(at))
		}
		Ok({ value: v, rest: r.rest })
	}

	## A header with a count or length: fix range (`fix_lo`, 5 or 4 bits by `fix_mask`), then 1/2/4-byte forms at `b8`, `b16`, `b32` (0 when the form has none).
	len_in : List(U8), U64, U8, U8, U8, U8, U8 -> Try({ len : U64, rest : U64 }, MsgPack.Err)
	len_in = |bytes, at, fix_lo, fix_mask, b8, b16, b32| {
		b = byte_at(bytes, at)?
		if b >= fix_lo and b <= fix_lo + fix_mask {
			Ok({ len: (b - fix_lo).to_u64(), rest: at + 1 })
		} else if b8 != 0 and b == b8 {
			n = be_in(bytes, at + 1, 1)?
			Ok({ len: n, rest: at + 2 })
		} else if b == b16 {
			n = be_in(bytes, at + 1, 2)?
			Ok({ len: n, rest: at + 3 })
		} else if b == b32 {
			n = be_in(bytes, at + 1, 4)?
			Ok({ len: n, rest: at + 5 })
		} else {
			Err(InvalidMsgPack(at))
		}
	}

	len_out : List(U8), U64, U8, U8, U8, U8 -> List(U8)
	len_out = |out, n, fix_lo, b8, b16, b32|
		if n < 16 or (fix_lo == 0xa0 and n < 32) {
			out.append(fix_lo + n.to_u8_wrap())
		} else if b8 != 0 and n < 0x100 {
			out.append(b8).append(n.to_u8_wrap())
		} else if n < 0x10000 {
			be_out(out.append(b16), n, 2)
		} else {
			be_out(out.append(b32), n, 4)
		}

	## One more in the big-endian map count whose low byte is at `at`.
	count_field : List(U8), U64 -> List(U8)
	count_field = |out, at| {
		n = out.get(at) ?? 0
		o = out.set(at, if (n == 255) 0 else n + 1) ?? []
		if (n == 255) count_field(o, at - 1) else o
	}

	str_head_in : List(U8), U64 -> Try({ len : U64, rest : U64 }, MsgPack.Err)
	str_head_in = |bytes, at| {
		h = len_in(bytes, at, 0xa0, 0x1f, 0xd9, 0xda, 0xdb)?
		if h.len > bytes.len() - h.rest {
			return Err(InvalidMsgPack(h.rest))
		}
		Ok(h)
	}

	str_in : List(U8), U64 -> Try({ value : Str, rest : U64 }, MsgPack.Err)
	str_in = |bytes, at| {
		h = str_head_in(bytes, at)?
		text = Str.from_utf8(bytes.sublist({ start: h.rest, len: h.len })) ? |_| InvalidMsgPack(h.rest)
		Ok({ value: text, rest: h.rest + h.len })
	}

	str_out : List(U8), Str -> List(U8)
	str_out = |out, text| {
		b = text.to_utf8()
		len_out(out, b.len(), 0xa0, 0xd9, 0xda, 0xdb).concat(b)
	}

	array_in : List(U8), U64 -> Try({ len : U64, rest : U64 }, MsgPack.Err)
	array_in = |bytes, at| count_ok(bytes, len_in(bytes, at, 0x90, 0x0f, 0, 0xdc, 0xdd)?)

	map_in : List(U8), U64 -> Try({ len : U64, rest : U64 }, MsgPack.Err)
	map_in = |bytes, at| count_ok(bytes, len_in(bytes, at, 0x80, 0x0f, 0, 0xde, 0xdf)?)

	count_ok : List(U8), { len : U64, rest : U64 } -> Try({ len : U64, rest : U64 }, MsgPack.Err)
	count_ok = |bytes, h| if (h.len > bytes.len() - h.rest) Err(InvalidMsgPack(h.rest)) else Ok(h)

	## bin8 of 16 little-endian bytes: the 128-bit numbers and Dec.
	wide_out : List(U8), U128 -> List(U8)
	wide_out = |out, n| {
		var $o = out.append(0xc4).append(16)
		for i in 0.U64..<16 {
			$o = $o.append(n.shr_zf_wrap((i * 8).to_u8_wrap()).to_u8_wrap())
		}
		$o
	}

	wide_in : List(U8), U64 -> Try({ value : U128, rest : U64 }, MsgPack.Err)
	wide_in = |bytes, at| {
		if byte_at(bytes, at)? != 0xc4 or byte_at(bytes, at + 1)? != 16 or at + 18 > bytes.len() {
			return Err(InvalidMsgPack(at))
		}
		var $v = 0.U128
		for i in 0.U64..<16 {
			b = bytes.get(at + 2 + i) ?? 0
			$v = $v.bitwise_or(b.to_u128().shl_wrap((i * 8).to_u8_wrap()))
		}
		Ok({ value: $v, rest: at + 18 })
	}

	## Skip one value of any type (an unknown record field): a count of values still to skip, no recursion.
	skip_value : List(U8), U64 -> Try(U64, MsgPack.Err)
	skip_value = |bytes, start| {
		var $at = start
		var $left = 1.U64
		while $left > 0 {
			$left = $left - 1
			b = byte_at(bytes, $at)?
			if b < 0x80 or b >= 0xe0 or b == 0xc0 or b == 0xc2 or b == 0xc3 {
				$at = $at + 1
			} else if b < 0x90 {
				$left = $left + 2 * (b - 0x80).to_u64()
				$at = $at + 1
			} else if b < 0xa0 {
				$left = $left + (b - 0x90).to_u64()
				$at = $at + 1
			} else if b < 0xc0 {
				$at = $at + 1 + (b - 0xa0).to_u64()
			} else if b == 0xc4 or b == 0xd9 {
				$at = $at + 2 + be_in(bytes, $at + 1, 1)?
			} else if b == 0xc5 or b == 0xda {
				$at = $at + 3 + be_in(bytes, $at + 1, 2)?
			} else if b == 0xc6 or b == 0xdb {
				$at = $at + 5 + be_in(bytes, $at + 1, 4)?
			} else if b == 0xc7 {
				$at = $at + 3 + be_in(bytes, $at + 1, 1)?
			} else if b == 0xc8 {
				$at = $at + 4 + be_in(bytes, $at + 1, 2)?
			} else if b == 0xc9 {
				$at = $at + 6 + be_in(bytes, $at + 1, 4)?
			} else if b == 0xca or b == 0xce or b == 0xd2 {
				$at = $at + 5
			} else if b == 0xcb or b == 0xcf or b == 0xd3 {
				$at = $at + 9
			} else if b == 0xcc or b == 0xd0 {
				$at = $at + 2
			} else if b == 0xcd or b == 0xd1 {
				$at = $at + 3
			} else if b >= 0xd4 and b <= 0xd8 {
				$at = $at + 2 + (1.U64).shl_wrap((b - 0xd4))
			} else if b == 0xdc {
				$left = $left + be_in(bytes, $at + 1, 2)?
				$at = $at + 3
			} else if b == 0xdd {
				$left = $left + be_in(bytes, $at + 1, 4)?
				$at = $at + 5
			} else if b == 0xde {
				$left = $left + 2 * be_in(bytes, $at + 1, 2)?
				$at = $at + 3
			} else if b == 0xdf {
				$left = $left + 2 * be_in(bytes, $at + 1, 4)?
				$at = $at + 5
			} else {
				return Err(InvalidMsgPack($at))
			}
			if $at > bytes.len() or $left > bytes.len() {
				return Err(InvalidMsgPack(start))
			}
		}
		Ok($at)
	}

	# ---------------------------------------------------------------- parse

	parse_str : MsgPack, U64 -> Try({ value : Str, rest : U64 }, MsgPack.Err)
	parse_str = |e, at| str_in(e.bytes, at)

	parse_bool : MsgPack, U64 -> Try({ value : Bool, rest : U64 }, MsgPack.Err)
	parse_bool = |e, at|
		match e.bytes.get(at) {
			Ok(0xc2) => Ok({ value: Bool.False, rest: at + 1 })
			Ok(0xc3) => Ok({ value: Bool.True, rest: at + 1 })
			_ => Err(InvalidMsgPack(at))
		}

	parse_u8 : MsgPack, U64 -> Try({ value : U8, rest : U64 }, MsgPack.Err)
	parse_u8 = |e, at| {
		r = unsigned_in(e.bytes, at, 255)?
		Ok({ value: r.value.to_u8_wrap(), rest: r.rest })
	}

	parse_u16 : MsgPack, U64 -> Try({ value : U16, rest : U64 }, MsgPack.Err)
	parse_u16 = |e, at| {
		r = unsigned_in(e.bytes, at, 65535)?
		Ok({ value: r.value.to_u16_wrap(), rest: r.rest })
	}

	parse_u32 : MsgPack, U64 -> Try({ value : U32, rest : U64 }, MsgPack.Err)
	parse_u32 = |e, at| {
		r = unsigned_in(e.bytes, at, 4294967295)?
		Ok({ value: r.value.to_u32_wrap(), rest: r.rest })
	}

	parse_u64 : MsgPack, U64 -> Try({ value : U64, rest : U64 }, MsgPack.Err)
	parse_u64 = |e, at| unsigned_in(e.bytes, at, 18446744073709551615)

	parse_i8 : MsgPack, U64 -> Try({ value : I8, rest : U64 }, MsgPack.Err)
	parse_i8 = |e, at| {
		r = signed_in(e.bytes, at, -128, 127)?
		Ok({ value: r.value.to_i8_wrap(), rest: r.rest })
	}

	parse_i16 : MsgPack, U64 -> Try({ value : I16, rest : U64 }, MsgPack.Err)
	parse_i16 = |e, at| {
		r = signed_in(e.bytes, at, -32768, 32767)?
		Ok({ value: r.value.to_i16_wrap(), rest: r.rest })
	}

	parse_i32 : MsgPack, U64 -> Try({ value : I32, rest : U64 }, MsgPack.Err)
	parse_i32 = |e, at| {
		r = signed_in(e.bytes, at, -2147483648, 2147483647)?
		Ok({ value: r.value.to_i32_wrap(), rest: r.rest })
	}

	parse_i64 : MsgPack, U64 -> Try({ value : I64, rest : U64 }, MsgPack.Err)
	parse_i64 = |e, at| signed_in(e.bytes, at, I64.lowest, I64.highest)

	parse_u128 : MsgPack, U64 -> Try({ value : U128, rest : U64 }, MsgPack.Err)
	parse_u128 = |e, at| wide_in(e.bytes, at)

	parse_i128 : MsgPack, U64 -> Try({ value : I128, rest : U64 }, MsgPack.Err)
	parse_i128 = |e, at| {
		r = wide_in(e.bytes, at)?
		Ok({ value: r.value.to_i128_wrap(), rest: r.rest })
	}

	parse_dec : MsgPack, U64 -> Try({ value : Dec, rest : U64 }, MsgPack.Err)
	parse_dec = |e, at| {
		r = wide_in(e.bytes, at)?
		Ok({ value: Dec.from_attos(r.value.to_i128_wrap()), rest: r.rest })
	}

	parse_f32 : MsgPack, U64 -> Try({ value : F32, rest : U64 }, MsgPack.Err)
	parse_f32 = |e, at| {
		if byte_at(e.bytes, at)? != 0xca {
			return Err(InvalidMsgPack(at))
		}
		v = be_in(e.bytes, at + 1, 4)?
		Ok({ value: F32.from_bits(v.to_u32_wrap()), rest: at + 5 })
	}

	parse_f64 : MsgPack, U64 -> Try({ value : F64, rest : U64 }, MsgPack.Err)
	parse_f64 = |e, at| {
		if byte_at(e.bytes, at)? != 0xcb {
			return Err(InvalidMsgPack(at))
		}
		v = be_in(e.bytes, at + 1, 8)?
		Ok({ value: F64.from_bits(v), rest: at + 9 })
	}

	parse_list_start : MsgPack, U64 -> Try([Counted({ len : U64, rest : U64 }), Uncounted(U64)], MsgPack.Err)
	parse_list_start = |e, at| Ok(Counted(array_in(e.bytes, at)?))

	parse_list_next : MsgPack, U64 -> Try([Item(U64), Done(U64)], MsgPack.Err)
	parse_list_next = |_, at| Err(InvalidMsgPack(at))

	parse_list_after_item : MsgPack, U64 -> Try([Continue(U64), Done(U64)], MsgPack.Err)
	parse_list_after_item = |_, at| Err(InvalidMsgPack(at))

	parse_tuple_start : MsgPack, U64, U64 -> Try(U64, MsgPack.Err)
	parse_tuple_start = |e, at, count| {
		h = array_in(e.bytes, at)?
		if (h.len == count) Ok(h.rest) else Err(InvalidMsgPack(at))
	}

	parse_tuple_next : MsgPack, U64, U64, U64 -> Try(U64, MsgPack.Err)
	parse_tuple_next = |_, at, _, _| Ok(at)

	parse_tuple_end : MsgPack, U64, U64 -> Try(U64, MsgPack.Err)
	parse_tuple_end = |_, at, _| Ok(at)

	parse_record_start : MsgPack, U64 -> Try([Counted({ len : U64, rest : U64 }), Uncounted(U64)], MsgPack.Err)
	parse_record_start = |e, at|
		# A 0.0.7 header can count absent fields, so it is not bound by the bytes left.
		if (e.old) Ok(Counted(len_in(e.bytes, at, 0x80, 0x0f, 0, 0xde, 0xdf)?)) else Ok(Counted(map_in(e.bytes, at)?))

	parse_record_field : MsgPack,
	Encoding.FieldName.FieldNames(_shape),
	U64 -> Try(
		[
			Field({ field : Encoding.FieldName(_shape), rest : U64 }),
			TryField({ name : Str, rest : U64 }),
			TryFieldCaseless({ name : Str, rest : U64 }),
			Continue(U64),
			Done(U64),
		],
		MsgPack.Err,
	)
	parse_record_field = |e, names, at| {
		h = match str_head_in(e.bytes, at) {
			Ok(head) => head
			# 0.0.7: the bytes end, or the next item or value starts, before the header's count.
			Err(err) => return if (e.old) Ok(Done(at)) else Err(err)
		}
		key = e.bytes.sublist({ start: h.rest, len: h.len })
		after = h.rest + h.len
		var $found = Err(NotFound)
		for f in names.iter() {
			if f.name().count_utf8_bytes() == h.len and f.name().to_utf8() == key {
				$found = Ok(f)
				break
			}
		}
		match $found {
			Ok(f) => Ok(Field({ field: f, rest: after }))
			# 0.0.7: a key that is not a field of this record is the next key of the parent.
			Err(_) => if (e.old) Ok(Done(at)) else Ok(Continue(skip_value(e.bytes, after)?))
		}
	}

	parse_record_after_field : MsgPack, U64 -> Try([Continue(U64), Done(U64)], MsgPack.Err)
	parse_record_after_field = |_, at| Ok(Continue(at))

	skip_record_field : MsgPack, U64 -> Try(U64, MsgPack.Err)
	skip_record_field = |e, at| skip_value(e.bytes, at)

	parse_dict_start : MsgPack, U64 -> Try([Counted({ len : U64, rest : U64 }), Uncounted(U64)], MsgPack.Err)
	parse_dict_start = |e, at| Ok(Counted(map_in(e.bytes, at)?))

	parse_dict_next : MsgPack, U64 -> Try([Entry(U64), Done(U64)], MsgPack.Err)
	parse_dict_next = |_, at| Err(InvalidMsgPack(at))

	parse_dict_after_key : MsgPack, U64 -> Try(U64, MsgPack.Err)
	parse_dict_after_key = |_, at| Ok(at)

	parse_dict_after_entry : MsgPack, U64 -> Try([Continue(U64), Done(U64)], MsgPack.Err)
	parse_dict_after_entry = |_, at| Ok(Continue(at))

	parse_tag_union : MsgPack, Encoding.ParseTagUnionSpec(a, MsgPack, U64, MsgPack.Err), U64 -> Try({ value : a, rest : U64 }, MsgPack.Err)
	parse_tag_union = |encoding, spec, at| {
		h = array_in(encoding.bytes, at)?
		name = str_in(encoding.bytes, h.rest)?
		Encoding.ParseTagUnionSpec.parse(
			spec,
			{
				tag: name.value,
				encoding,
				state: name.rest,
				start_payloads: |st, count| if (count + 1 == h.len) Ok(st) else Err(InvalidMsgPack(at)),
				next_payload: |st, _, _| Ok(st),
				finish_payloads: |st, _| Ok(st),
				missing: InvalidMsgPack(at),
			},
		)
	}

	parse_key_str : MsgPack, U64 -> Try({ value : Str, rest : U64 }, MsgPack.Err)
	parse_key_str = |encoding, at| MsgPack.parse_str(encoding, at)

	parse_key_bool : MsgPack, U64 -> Try({ value : Bool, rest : U64 }, MsgPack.Err)
	parse_key_bool = |encoding, at| MsgPack.parse_bool(encoding, at)

	parse_key_u8 : MsgPack, U64 -> Try({ value : U8, rest : U64 }, MsgPack.Err)
	parse_key_u8 = |encoding, at| MsgPack.parse_u8(encoding, at)

	parse_key_i8 : MsgPack, U64 -> Try({ value : I8, rest : U64 }, MsgPack.Err)
	parse_key_i8 = |encoding, at| MsgPack.parse_i8(encoding, at)

	parse_key_u16 : MsgPack, U64 -> Try({ value : U16, rest : U64 }, MsgPack.Err)
	parse_key_u16 = |encoding, at| MsgPack.parse_u16(encoding, at)

	parse_key_i16 : MsgPack, U64 -> Try({ value : I16, rest : U64 }, MsgPack.Err)
	parse_key_i16 = |encoding, at| MsgPack.parse_i16(encoding, at)

	parse_key_u32 : MsgPack, U64 -> Try({ value : U32, rest : U64 }, MsgPack.Err)
	parse_key_u32 = |encoding, at| MsgPack.parse_u32(encoding, at)

	parse_key_i32 : MsgPack, U64 -> Try({ value : I32, rest : U64 }, MsgPack.Err)
	parse_key_i32 = |encoding, at| MsgPack.parse_i32(encoding, at)

	parse_key_u64 : MsgPack, U64 -> Try({ value : U64, rest : U64 }, MsgPack.Err)
	parse_key_u64 = |encoding, at| MsgPack.parse_u64(encoding, at)

	parse_key_i64 : MsgPack, U64 -> Try({ value : I64, rest : U64 }, MsgPack.Err)
	parse_key_i64 = |encoding, at| MsgPack.parse_i64(encoding, at)

	parse_key_u128 : MsgPack, U64 -> Try({ value : U128, rest : U64 }, MsgPack.Err)
	parse_key_u128 = |encoding, at| MsgPack.parse_u128(encoding, at)

	parse_key_i128 : MsgPack, U64 -> Try({ value : I128, rest : U64 }, MsgPack.Err)
	parse_key_i128 = |encoding, at| MsgPack.parse_i128(encoding, at)

	parse_key_dec : MsgPack, U64 -> Try({ value : Dec, rest : U64 }, MsgPack.Err)
	parse_key_dec = |encoding, at| MsgPack.parse_dec(encoding, at)

	parse_key_f32 : MsgPack, U64 -> Try({ value : F32, rest : U64 }, MsgPack.Err)
	parse_key_f32 = |encoding, at| MsgPack.parse_f32(encoding, at)

	parse_key_f64 : MsgPack, U64 -> Try({ value : F64, rest : U64 }, MsgPack.Err)
	parse_key_f64 = |encoding, at| MsgPack.parse_f64(encoding, at)

	# ---------------------------------------------------------------- encode

	encode_str : Str, List(U8) -> Try(List(U8), _never_fails)
	encode_str = |text, out| Ok(str_out(out, text))

	encode_bool : Bool, List(U8) -> Try(List(U8), _never_fails)
	encode_bool = |b, out| Ok(out.append(if (b) 0xc3 else 0xc2))

	encode_u8 : U8, List(U8) -> Try(List(U8), _never_fails)
	encode_u8 = |n, out| Ok(uint_out(out, n.to_u64()))

	encode_u16 : U16, List(U8) -> Try(List(U8), _never_fails)
	encode_u16 = |n, out| Ok(uint_out(out, n.to_u64()))

	encode_u32 : U32, List(U8) -> Try(List(U8), _never_fails)
	encode_u32 = |n, out| Ok(uint_out(out, n.to_u64()))

	encode_u64 : U64, List(U8) -> Try(List(U8), _never_fails)
	encode_u64 = |n, out| Ok(uint_out(out, n))

	encode_i8 : I8, List(U8) -> Try(List(U8), _never_fails)
	encode_i8 = |n, out| Ok(sint_out(out, n.to_i64()))

	encode_i16 : I16, List(U8) -> Try(List(U8), _never_fails)
	encode_i16 = |n, out| Ok(sint_out(out, n.to_i64()))

	encode_i32 : I32, List(U8) -> Try(List(U8), _never_fails)
	encode_i32 = |n, out| Ok(sint_out(out, n.to_i64()))

	encode_i64 : I64, List(U8) -> Try(List(U8), _never_fails)
	encode_i64 = |n, out| Ok(sint_out(out, n))

	encode_u128 : U128, List(U8) -> Try(List(U8), _never_fails)
	encode_u128 = |n, out| Ok(wide_out(out, n))

	encode_i128 : I128, List(U8) -> Try(List(U8), _never_fails)
	encode_i128 = |n, out| Ok(wide_out(out, n.to_u128_wrap()))

	encode_dec : Dec, List(U8) -> Try(List(U8), _never_fails)
	encode_dec = |n, out| Ok(wide_out(out, n.to_attos().to_u128_wrap()))

	encode_f32 : F32, List(U8) -> Try(List(U8), _never_fails)
	encode_f32 = |n, out| Ok(be_out(out.append(0xca), n.to_bits().to_u64(), 4))

	encode_f64 : F64, List(U8) -> Try(List(U8), _never_fails)
	encode_f64 = |n, out| Ok(be_out(out.append(0xcb), n.to_bits(), 8))

	encode_list : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_list = |out, count, write_items| write_items(len_out(out, count, 0x90, 0, 0xdc, 0xdd), |acc, write_item| write_item(acc))

	encode_tuple : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_tuple = |out, count, write_items| write_items(len_out(out, count, 0x90, 0, 0xdc, 0xdd), |acc, write_item| write_item(acc))

	encode_record : List(U8), U64, (List(U8), (List(U8), Str, (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_record = |out, count, write_fields| {
		if out.first() == Ok(0xc1) {
			# encode_old: the 0.0.7 header, the declared count.
			return write_fields(len_out(out, count, 0x80, 0, 0xde, 0xdf), |acc, name, write_value| write_value(str_out(acc, name)))
		}
		# `count` also has the absent `?:` and `Try(_, [Missing])` fields, so the header starts at 0 and each written field adds one.
		head = if (count < 16) out.append(0x80) else out.append(0xde).append(0).append(0)
		last = head.len() - 1
		write_fields(head, |acc, name, write_value| write_value(str_out(count_field(acc, last), name)))
	}

	encode_tag : List(U8), Str, U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_tag = |out, tag, count, write_payloads| write_payloads(str_out(len_out(out, count + 1, 0x90, 0, 0xdc, 0xdd), tag), |acc, write_item| write_item(acc))

	encode_dict : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_dict = |out, count, write_entries|
		write_entries(
			len_out(out, count, 0x80, 0, 0xde, 0xdf),
			|acc, write_key, write_value| {
				k = write_key(acc)?
				write_value(k)
			},
		)

	encode_key_str : MsgPack, Str, List(U8) -> Try(List(U8), _never_fails)
	encode_key_str = |_, key, out| MsgPack.encode_str(key, out)

	encode_key_bool : MsgPack, Bool, List(U8) -> Try(List(U8), _never_fails)
	encode_key_bool = |_, key, out| MsgPack.encode_bool(key, out)

	encode_key_u8 : MsgPack, U8, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u8 = |_, key, out| MsgPack.encode_u8(key, out)

	encode_key_i8 : MsgPack, I8, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i8 = |_, key, out| MsgPack.encode_i8(key, out)

	encode_key_u16 : MsgPack, U16, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u16 = |_, key, out| MsgPack.encode_u16(key, out)

	encode_key_i16 : MsgPack, I16, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i16 = |_, key, out| MsgPack.encode_i16(key, out)

	encode_key_u32 : MsgPack, U32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u32 = |_, key, out| MsgPack.encode_u32(key, out)

	encode_key_i32 : MsgPack, I32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i32 = |_, key, out| MsgPack.encode_i32(key, out)

	encode_key_u64 : MsgPack, U64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u64 = |_, key, out| MsgPack.encode_u64(key, out)

	encode_key_i64 : MsgPack, I64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i64 = |_, key, out| MsgPack.encode_i64(key, out)

	encode_key_u128 : MsgPack, U128, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u128 = |_, key, out| MsgPack.encode_u128(key, out)

	encode_key_i128 : MsgPack, I128, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i128 = |_, key, out| MsgPack.encode_i128(key, out)

	encode_key_dec : MsgPack, Dec, List(U8) -> Try(List(U8), _never_fails)
	encode_key_dec = |_, key, out| MsgPack.encode_dec(key, out)

	encode_key_f32 : MsgPack, F32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_f32 = |_, key, out| MsgPack.encode_f32(key, out)

	encode_key_f64 : MsgPack, F64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_f64 = |_, key, out| MsgPack.encode_f64(key, out)

}

# ---------------------------------------------------------------- records with absent fields

Opt : { a : U8, z : Try(U8, [Missing]) }

Dflt : { a : U8, z ?: U8 }

Nest : { p : Opt, q : Dflt, z : U8 }

Wide : { f01 : U8, f02 : U8, f03 : U8, f04 : U8, f05 : U8, f06 : U8, f07 : U8, f08 : U8, f09 : U8, f10 : U8, f11 : U8, f12 : U8, f13 : U8, f14 : U8, f15 : U8, z : Try(U8, [Missing]) }

opt_enc : Opt -> List(U8)
opt_enc = |v| MsgPack.encode(v)

opt_back : Opt -> Bool
opt_back = |v| {
	r : Try(Opt, MsgPack.Err)
	r = MsgPack.parse(opt_enc(v))
	r == Ok(v)
}

dflt_enc : Dflt -> List(U8)
dflt_enc = |v| MsgPack.encode(v)

dflt_back : Dflt -> Bool
dflt_back = |v| {
	r : Try(Dflt, MsgPack.Err)
	r = MsgPack.parse(dflt_enc(v))
	r == Ok(v)
}

# An absent field is not in the header's count; a present one is.
expect opt_enc({ a: 1, z: Err(Missing) }) == [0x81, 0xa1, 0x61, 0x01]

expect opt_enc({ a: 1, z: Ok(2) }) == [0x82, 0xa1, 0x61, 0x01, 0xa1, 0x7a, 0x02]

expect dflt_enc({ a: 1 }) == [0x81, 0xa1, 0x61, 0x01]

expect dflt_enc({ a: 1, z: 2 }) == [0x82, 0xa1, 0x61, 0x01, 0xa1, 0x7a, 0x02]

expect opt_back({ a: 1, z: Err(Missing) }) and opt_back({ a: 1, z: Ok(2) }) and dflt_back({ a: 1 }) and dflt_back({ a: 1, z: 2 })

# Every field absent: an empty map.
expect {
	v : { z : Try(U8, [Missing]) }
	v = { z: Err(Missing) }
	r : Try({ z : Try(U8, [Missing]) }, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(v))
	MsgPack.encode(v) == [0x80] and r == Ok(v)
}

# A record inside a record: each header counts its own fields only.
expect {
	v : Nest
	v = { p: { a: 1, z: Err(Missing) }, q: { a: 2 }, z: 3 }
	r : Try(Nest, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(v))
	bytes = [0x83, 0xa1, 0x70, 0x81, 0xa1, 0x61, 0x01, 0xa1, 0x71, 0x81, 0xa1, 0x61, 0x02, 0xa1, 0x7a, 0x03]
	MsgPack.encode(v) == bytes and r == Ok(v)
}

expect {
	v : List(Opt)
	v = [{ a: 1, z: Err(Missing) }, { a: 2, z: Ok(3) }, { a: 4, z: Err(Missing) }]
	r : Try(List(Opt), MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(v))
	r == Ok(v)
}

# 16 fields or more have a `map 16` header.
expect {
	v : Wide
	v = { f01: 1, f02: 2, f03: 3, f04: 4, f05: 5, f06: 6, f07: 7, f08: 8, f09: 9, f10: 10, f11: 11, f12: 12, f13: 13, f14: 14, f15: 15, z: Err(Missing) }
	r : Try(Wide, MsgPack.Err)
	r = MsgPack.parse(MsgPack.encode(v))
	MsgPack.encode(v).sublist({ start: 0, len: 3 }) == [0xde, 0x00, 0x0f] and r == Ok(v)
}

expect {
	v : Wide
	v = { f01: 1, f02: 2, f03: 3, f04: 4, f05: 5, f06: 6, f07: 7, f08: 8, f09: 9, f10: 10, f11: 11, f12: 12, f13: 13, f14: 14, f15: 15, z: Ok(16) }
	MsgPack.encode(v).sublist({ start: 0, len: 3 }) == [0xde, 0x00, 0x10]
}

# The count carries into its high byte.
expect {
	out : Try(List(U8), [])
	out = MsgPack.encode_record(
		[],
		300,
		|start, field| {
			var $o = start
			for _ in 0.U64..<257 {
				$o = field($o, "", |s| Ok(s))?
			}
			Ok($o)
		},
	)
	match out {
		Ok(bytes) => bytes.sublist({ start: 0, len: 3 }) == [0xde, 0x01, 0x01]
	}
}

# ---------------------------------------------------------------- bytes that 0.0.7 wrote

# 0.0.7 wrote the declared field count as the map header, and only the present fields.
Two : { a : U8, y : Try(U8, [Missing]), z ?: U8 }

Mid : { a : Try(U8, [Missing]), b : U8, z : Try(U8, [Missing]) }

Pair : { p : Opt, w : Two, x : U8 }

Clash : { q : Dflt, z : U8 }

Twin : { q : Opt, z : Try(U8, [Missing]) }

expect {
	r : Try(Opt, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x61, 0x01])
	r == Ok({ a: 1, z: Err(Missing) })
}

expect {
	r : Try(Dflt, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x61, 0x01])
	r == Ok({ a: 1 })
}

expect {
	r : Try(Two, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x61, 0x01])
	r == Ok({ a: 1, y: Err(Missing) })
}

expect {
	r : Try(Mid, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x62, 0x01])
	r == Ok({ a: Err(Missing), b: 1, z: Err(Missing) })
}

# Every field absent, at the end of the bytes: the count is larger than the bytes left.
expect {
	r : Try({ e : { z : Try(U8, [Missing]) } }, MsgPack.Err)
	r = MsgPack.parse([0x81, 0xa1, 0x65, 0x81])
	r == Ok({ e: { z: Err(Missing) } })
}

# Nested: the key of the parent (`w`, `x`) is not a field of the child, so it ends the child.
expect {
	r : Try(Pair, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x70, 0x82, 0xa1, 0x61, 0x01, 0xa1, 0x77, 0x83, 0xa1, 0x61, 0x02, 0xa1, 0x78, 0x03])
	r == Ok({ p: { a: 1, z: Err(Missing) }, w: { a: 2, y: Err(Missing) }, x: 3 })
}

# In a list: the next item starts with a map header, not a key.
expect {
	r : Try(List(Two), MsgPack.Err)
	r = MsgPack.parse([0x93, 0x83, 0xa1, 0x61, 0x01, 0x83, 0xa1, 0x61, 0x02, 0xa1, 0x79, 0x05, 0xa1, 0x7a, 0x06, 0x83, 0xa1, 0x61, 0x03, 0xa1, 0x7a, 0x07])
	r == Ok([{ a: 1, y: Err(Missing) }, { a: 2, y: Ok(5), z: 6 }, { a: 3, y: Err(Missing), z: 7 }])
}

# 16 declared fields, 15 written: `map 16` with the count 16.
expect {
	var $b = [0xde, 0x00, 0x10]
	for n in 1.U8..<16 {
		$b = $b.concat([0xa3, 0x66, 0x30 + n // 10, 0x30 + n % 10, n])
	}
	r : Try(Wide, MsgPack.Err)
	r = MsgPack.parse($b)
	r == Ok({ f01: 1, f02: 2, f03: 3, f04: 4, f05: 5, f06: 6, f07: 7, f08: 8, f09: 9, f10: 10, f11: 11, f12: 12, f13: 13, f14: 14, f15: 15, z: Err(Missing) })
}

# The 0.0.7 form of a value: each header has the declared count.
expect {
	v : Opt
	v = { a: 1, z: Err(Missing) }
	w : List(Opt)
	w = [{ a: 1, z: Ok(2) }]
	MsgPack.encode_old(v) == [0x82, 0xa1, 0x61, 0x01] and MsgPack.encode_old(w) == [0x91, 0x82, 0xa1, 0x61, 0x01, 0xa1, 0x7a, 0x02]
}

# Not repaired: the absent `q.z` has the name of the next key of the parent. `q` reads it, so `z` is missing; the error is that of the strict read.
expect {
	r : Try(Clash, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x71, 0x82, 0xa1, 0x61, 0x02, 0xa1, 0x7a, 0x03])
	r == Err(InvalidMsgPack(10))
}

# Two 0.0.7 readings of the same bytes (`q.z` or `z`): the child reads the key.
expect {
	r : Try(Twin, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x71, 0x82, 0xa1, 0x61, 0x02, 0xa1, 0x7a, 0x03])
	r == Ok({ q: { a: 2, z: Ok(3) }, z: Err(Missing) })
}

# Bytes that 0.0.7 could not write stay errors: a header above the declared count.
expect {
	r : Try(Opt, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x61, 0x01])
	r == Err(InvalidMsgPack(4))
}

expect {
	r : Try(Opt, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x61, 0x01, 0xa1, 0x7a, 0x02])
	r == Err(InvalidMsgPack(7))
}

# A required field that is absent.
expect {
	r : Try({ a : U8, b : U8 }, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x61, 0x01])
	r == Err(InvalidMsgPack(4))
}

# Fields out of order under a header that counts more pairs than the bytes have.
expect {
	r : Try(Mid, MsgPack.Err)
	r = MsgPack.parse([0x83, 0xa1, 0x7a, 0x01, 0xa1, 0x62, 0x02])
	r == Err(InvalidMsgPack(7))
}

# A key of the parent that is an earlier field of the child: the order is not that of 0.0.7.
expect {
	r : Try({ q : Mid, a : Try(U8, [Missing]) }, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x71, 0x83, 0xa1, 0x7a, 0x01, 0xa1, 0x62, 0x02, 0xa1, 0x61, 0x03])
	r.is_err()
}

# A field that the type lacks is still skipped in valid bytes.
expect {
	r : Try(Opt, MsgPack.Err)
	r = MsgPack.parse([0x82, 0xa1, 0x61, 0x01, 0xa1, 0x6b, 0x05])
	r == Ok({ a: 1, z: Err(Missing) })
}
