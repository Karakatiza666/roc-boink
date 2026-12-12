## `Bin`: a compact binary format on the compiler's codec protocol (`encoder_for`,
## `parser_for`), so every record, tuple, tag union, list, set, `Dict` and number gets
## it with no code, as with `Json`. Version 1.
##
## The reader's type gives the shape, so values carry no type tags. Records and tags
## carry names, so values survive added, removed and reordered fields and tags.
##
## | Shape | Bytes |
## |---|---|
## | whole value | header byte `0xB1`, then the value; without it `InvalidBin(0)` |
## | varint (counts, lengths) | unsigned LEB128, at most 10 bytes, shortest form only |
## | `U8` to `U128`, `I8` to `I128` | fixed width, little-endian, two's complement: an `I64` is 8 bytes |
## | `Dec` | its `I128` attos (`Dec.to_attos`), 16 bytes |
## | `F32`, `F64` | IEEE 754 bits (NaN and infinities kept) |
## | `Bool` | one byte, 0 or 1; any other byte is invalid |
## | `Str` | varint byte length, then UTF-8 (checked on read) |
## | `List`, `Set` | varint count, then the items |
## | tuple, tag payloads | the items in order, no count (the type fixes the arity) |
## | record | varint field count, then per field: the name (`Str`), the value's byte length (varint), the value. Any order is read; a field the type lacks is skipped by its length; a missing `?:` or `Try(_, [Missing])` field is absent; a missing required field is `MissingField(name)` |
## | tag union | the tag name (`Str`), then its payloads |
## | `Dict` | varint count, then key and value per entry; a key by its own encoding |
##
## `Bin.encode(-1.I64)` is `[0xB1, 255, 255, 255, 255, 255, 255, 255, 255]`; `{ n: 5.U8 }` is
## `B1 01 01 6E 01 05`; `Run(3.U64)` is `B1 03 52 75 6E 03 00 00 00 00 00 00 00`.
## A count (list, set, dict, record) larger than the bytes left is `InvalidBin`, so a corrupt
## count cannot ask for memory the input does not hold. Trailing bytes are invalid.
##
## ```roc
## bytes = Bin.encode(laps)
## laps2 : Try(List(I64), _)
## laps2 = Bin.parse(bytes)
## ```
Bin := [Bin].{

	## The reader's cursor: the bytes, the position, and the byte length of the record field
	## just read (for `skip_record_field`).
	In : { bytes : List(U8), at : U64, skip : U64 }

	## `InvalidBin(at)`: the bytes are not a value of the type, `at` the byte position (0 for a
	## missing header). `MissingField(name)`: a record field the type requires is absent.
	Err : [InvalidBin(U64), MissingField(Str)]

	## Names the requirement that a value can be written as `Bin` (a signature can say it
	## without naming the encoder's internal types).
	a.Encodable(err) :
		where [
			a.encoder_for : Bin -> (a, List(U8) -> Try(List(U8), err)),
		]

	## Names the requirement that a value can be read from `Bin`.
	a.Parseable(errs) :
		where [
			a.parser_for : Bin -> (Bin.In -> Try({ value : a, rest : Bin.In }, errs)),
		]

	## The bytes of `value`: the header byte and the value. A value of any type with no
	## function in it has an encoding, and `Bin` never fails to write one.
	encode : a -> List(U8) where [a.Encodable([])]
	encode = |value| {
		Shape : a
		enc = Shape.encoder_for(Bin.Bin)
		match enc(value, [0xB1]) {
			Ok(out) => out
		}
	}

	## The value in `bytes`: the header, one value of the type, then no more bytes.
	parse : List(U8) -> Try(a, Bin.Err) where [a.Parseable(Bin.Err)]
	parse = |bytes| {
		Shape : a
		if bytes.first() != Ok(0xB1) {
			return Err(InvalidBin(0))
		}
		p = Shape.parser_for(Bin.Bin)
		r = p({ bytes, at: 1, skip: 0 })?
		if (r.rest.at == bytes.len()) Ok(r.value) else Err(InvalidBin(r.rest.at))
	}

	# ---------------------------------------------------------------- helpers

	rename_field : Bin, Str -> Str
	rename_field = |_, name| name

	missing_field : Bin, Str -> Bin.Err
	missing_field = |_, name| MissingField(name)

	invalid_value : Bin, Bin.In -> Bin.Err
	invalid_value = |_, s| InvalidBin(s.at)

	varint_out : List(U8), U64 -> List(U8)
	varint_out = |out, n| {
		var $o = out
		var $v = n
		while $v >= 0x80 {
			$o = $o.append(($v.bitwise_and(0x7f).bitwise_or(0x80)).to_u8_wrap())
			$v = $v.shr_zf_wrap(7)
		}
		$o.append($v.to_u8_wrap())
	}

	## Unsigned LEB128: at most 10 bytes (the tenth carries one bit), no padding byte.
	varint_in : Bin.In -> Try({ value : U64, rest : Bin.In }, Bin.Err)
	varint_in = |s| {
		var $at = s.at
		var $v = 0.U64
		var $shift = 0.U8
		var $last = 0.U8
		var $done = Bool.False
		while !$done {
			b = s.bytes.get($at) ? |_| InvalidBin($at)
			if $shift == 63 and b > 1 {
				return Err(InvalidBin($at))
			}
			$v = $v.bitwise_or(b.to_u64().bitwise_and(0x7f).shl_wrap($shift))
			$shift = $shift + 7
			$at = $at + 1
			$last = b
			$done = b < 0x80
		}
		if $at - s.at > 1 and $last == 0 {
			return Err(InvalidBin($at - 1))
		}
		Ok({ value: $v, rest: { bytes: s.bytes, at: $at, skip: 0 } })
	}

	## `width` bytes (1 to 8), little-endian.
	uint_out : List(U8), U64, U64 -> List(U8)
	uint_out = |out, n, width| {
		var $o = out
		for i in 0.U64..<width {
			$o = $o.append(n.shr_zf_wrap((i * 8).to_u8_wrap()).to_u8_wrap())
		}
		$o
	}

	uint_in : Bin.In, U64 -> Try({ value : U64, rest : Bin.In }, Bin.Err)
	uint_in = |s, width| {
		if s.at + width > s.bytes.len() {
			return Err(InvalidBin(s.at))
		}
		var $v = 0.U64
		for i in 0.U64..<width {
			b = s.bytes.get(s.at + i) ?? 0
			$v = $v.bitwise_or(b.to_u64().shl_wrap((i * 8).to_u8_wrap()))
		}
		Ok({ value: $v, rest: { bytes: s.bytes, at: s.at + width, skip: 0 } })
	}

	u128_out : List(U8), U128 -> List(U8)
	u128_out = |out, n| uint_out(uint_out(out, n.to_u64_wrap(), 8), n.shr_zf_wrap(64).to_u64_wrap(), 8)

	u128_in : Bin.In -> Try({ value : U128, rest : Bin.In }, Bin.Err)
	u128_in = |s| {
		lo = uint_in(s, 8)?
		hi = uint_in(lo.rest, 8)?
		Ok({ value: hi.value.to_u128().shl_wrap(64).bitwise_or(lo.value.to_u128()), rest: hi.rest })
	}

	str_in : Bin.In -> Try({ value : Str, rest : Bin.In }, Bin.Err)
	str_in = |s| {
		n = varint_in(s)?
		at = n.rest.at
		if n.value > s.bytes.len() - at {
			return Err(InvalidBin(at))
		}
		text = Str.from_utf8(s.bytes.sublist({ start: at, len: n.value })) ? |_| InvalidBin(at)
		Ok({ value: text, rest: { bytes: s.bytes, at: at + n.value, skip: 0 } })
	}

	str_out : List(U8), Str -> List(U8)
	str_out = |out, text| {
		b = text.to_utf8()
		varint_out(out, b.len()).concat(b)
	}

	## A count of items or fields: each takes at least one byte, so a count above the bytes
	## left is corrupt (and would preallocate memory the input does not hold).
	count_in : Bin.In -> Try({ len : U64, rest : Bin.In }, Bin.Err)
	count_in = |s| {
		n = varint_in(s)?
		if n.value > s.bytes.len() - n.rest.at {
			return Err(InvalidBin(s.at))
		}
		Ok({ len: n.value, rest: n.rest })
	}

	# ---------------------------------------------------------------- parse

	parse_str : Bin, Bin.In -> Try({ value : Str, rest : Bin.In }, Bin.Err)
	parse_str = |_, s| str_in(s)

	parse_bool : Bin, Bin.In -> Try({ value : Bool, rest : Bin.In }, Bin.Err)
	parse_bool = |_, s|
		match s.bytes.get(s.at) {
			Ok(0) => Ok({ value: Bool.False, rest: { bytes: s.bytes, at: s.at + 1, skip: 0 } })
			Ok(1) => Ok({ value: Bool.True, rest: { bytes: s.bytes, at: s.at + 1, skip: 0 } })
			_ => Err(InvalidBin(s.at))
		}

	parse_u8 : Bin, Bin.In -> Try({ value : U8, rest : Bin.In }, Bin.Err)
	parse_u8 = |_, s| {
		r = uint_in(s, 1)?
		Ok({ value: r.value.to_u8_wrap(), rest: r.rest })
	}

	parse_i8 : Bin, Bin.In -> Try({ value : I8, rest : Bin.In }, Bin.Err)
	parse_i8 = |_, s| {
		r = uint_in(s, 1)?
		Ok({ value: r.value.to_u8_wrap().to_i8_wrap(), rest: r.rest })
	}

	parse_u16 : Bin, Bin.In -> Try({ value : U16, rest : Bin.In }, Bin.Err)
	parse_u16 = |_, s| {
		r = uint_in(s, 2)?
		Ok({ value: r.value.to_u16_wrap(), rest: r.rest })
	}

	parse_i16 : Bin, Bin.In -> Try({ value : I16, rest : Bin.In }, Bin.Err)
	parse_i16 = |_, s| {
		r = uint_in(s, 2)?
		Ok({ value: r.value.to_u16_wrap().to_i16_wrap(), rest: r.rest })
	}

	parse_u32 : Bin, Bin.In -> Try({ value : U32, rest : Bin.In }, Bin.Err)
	parse_u32 = |_, s| {
		r = uint_in(s, 4)?
		Ok({ value: r.value.to_u32_wrap(), rest: r.rest })
	}

	parse_i32 : Bin, Bin.In -> Try({ value : I32, rest : Bin.In }, Bin.Err)
	parse_i32 = |_, s| {
		r = uint_in(s, 4)?
		Ok({ value: r.value.to_u32_wrap().to_i32_wrap(), rest: r.rest })
	}

	parse_u64 : Bin, Bin.In -> Try({ value : U64, rest : Bin.In }, Bin.Err)
	parse_u64 = |_, s| uint_in(s, 8)

	parse_i64 : Bin, Bin.In -> Try({ value : I64, rest : Bin.In }, Bin.Err)
	parse_i64 = |_, s| {
		r = uint_in(s, 8)?
		Ok({ value: r.value.to_i64_wrap(), rest: r.rest })
	}

	parse_u128 : Bin, Bin.In -> Try({ value : U128, rest : Bin.In }, Bin.Err)
	parse_u128 = |_, s| u128_in(s)

	parse_i128 : Bin, Bin.In -> Try({ value : I128, rest : Bin.In }, Bin.Err)
	parse_i128 = |_, s| {
		r = u128_in(s)?
		Ok({ value: r.value.to_i128_wrap(), rest: r.rest })
	}

	parse_dec : Bin, Bin.In -> Try({ value : Dec, rest : Bin.In }, Bin.Err)
	parse_dec = |_, s| {
		r = u128_in(s)?
		Ok({ value: Dec.from_attos(r.value.to_i128_wrap()), rest: r.rest })
	}

	parse_f32 : Bin, Bin.In -> Try({ value : F32, rest : Bin.In }, Bin.Err)
	parse_f32 = |_, s| {
		r = uint_in(s, 4)?
		Ok({ value: F32.from_bits(r.value.to_u32_wrap()), rest: r.rest })
	}

	parse_f64 : Bin, Bin.In -> Try({ value : F64, rest : Bin.In }, Bin.Err)
	parse_f64 = |_, s| {
		r = uint_in(s, 8)?
		Ok({ value: F64.from_bits(r.value), rest: r.rest })
	}

	parse_list_start : Bin, Bin.In -> Try([Counted({ len : U64, rest : Bin.In }), Uncounted(Bin.In)], Bin.Err)
	parse_list_start = |_, s| {
		n = count_in(s)?
		Ok(Counted(n))
	}

	# A counted list never asks for these.
	parse_list_next : Bin, Bin.In -> Try([Item(Bin.In), Done(Bin.In)], Bin.Err)
	parse_list_next = |_, s| Err(InvalidBin(s.at))

	parse_list_after_item : Bin, Bin.In -> Try([Continue(Bin.In), Done(Bin.In)], Bin.Err)
	parse_list_after_item = |_, s| Err(InvalidBin(s.at))

	parse_tuple_start : Bin, Bin.In, U64 -> Try(Bin.In, Bin.Err)
	parse_tuple_start = |_, s, _| Ok(s)

	parse_tuple_next : Bin, Bin.In, U64, U64 -> Try(Bin.In, Bin.Err)
	parse_tuple_next = |_, s, _, _| Ok(s)

	parse_tuple_end : Bin, Bin.In, U64 -> Try(Bin.In, Bin.Err)
	parse_tuple_end = |_, s, _| Ok(s)

	parse_record_start : Bin, Bin.In -> Try([Counted({ len : U64, rest : Bin.In }), Uncounted(Bin.In)], Bin.Err)
	parse_record_start = |_, s| {
		n = count_in(s)?
		Ok(Counted(n))
	}

	# A field is its name, the byte length of its value, then the value. The length lets
	# a reader skip a field its type does not have: it rides in the cursor's `skip`.
	parse_record_field : Bin,
	Encoding.FieldName.FieldNames(_shape),
	Bin.In -> Try(
		[
			Field({ field : Encoding.FieldName(_shape), rest : Bin.In }),
			TryField({ name : Str, rest : Bin.In }),
			TryFieldCaseless({ name : Str, rest : Bin.In }),
			Continue(Bin.In),
			Done(Bin.In),
		],
		Bin.Err,
	)
	parse_record_field = |_, _, s| {
		name = str_in(s)?
		len = varint_in(name.rest)?
		Ok(TryField({ name: name.value, rest: { bytes: s.bytes, at: len.rest.at, skip: len.value } }))
	}

	parse_record_after_field : Bin, Bin.In -> Try([Continue(Bin.In), Done(Bin.In)], Bin.Err)
	parse_record_after_field = |_, s| Ok(Continue(s))

	skip_record_field : Bin, Bin.In -> Try(Bin.In, Bin.Err)
	skip_record_field = |_, s| {
		if s.skip > s.bytes.len() - s.at {
			return Err(InvalidBin(s.at))
		}
		Ok({ bytes: s.bytes, at: s.at + s.skip, skip: 0 })
	}

	parse_dict_start : Bin, Bin.In -> Try([Counted({ len : U64, rest : Bin.In }), Uncounted(Bin.In)], Bin.Err)
	parse_dict_start = |_, s| {
		n = count_in(s)?
		Ok(Counted(n))
	}

	parse_dict_next : Bin, Bin.In -> Try([Entry(Bin.In), Done(Bin.In)], Bin.Err)
	parse_dict_next = |_, s| Err(InvalidBin(s.at))

	parse_dict_after_key : Bin, Bin.In -> Try(Bin.In, Bin.Err)
	parse_dict_after_key = |_, s| Ok(s)

	parse_dict_after_entry : Bin, Bin.In -> Try([Continue(Bin.In), Done(Bin.In)], Bin.Err)
	parse_dict_after_entry = |_, s| Ok(Continue(s))

	parse_tag_union : Bin, Encoding.ParseTagUnionSpec(a, Bin, Bin.In, Bin.Err), Bin.In -> Try({ value : a, rest : Bin.In }, Bin.Err)
	parse_tag_union = |encoding, spec, s| {
		name = str_in(s)?
		Encoding.ParseTagUnionSpec.parse(
			spec,
			{
				tag: name.value,
				encoding,
				state: name.rest,
				start_payloads: |st, _| Ok(st),
				next_payload: |st, _, _| Ok(st),
				finish_payloads: |st, _| Ok(st),
				missing: InvalidBin(s.at),
			},
		)
	}

	# A key is written and read by its own encoding.
	parse_key_str : Bin, Bin.In -> Try({ value : Str, rest : Bin.In }, Bin.Err)
	parse_key_str = |encoding, s| Bin.parse_str(encoding, s)

	parse_key_bool : Bin, Bin.In -> Try({ value : Bool, rest : Bin.In }, Bin.Err)
	parse_key_bool = |encoding, s| Bin.parse_bool(encoding, s)

	parse_key_u8 : Bin, Bin.In -> Try({ value : U8, rest : Bin.In }, Bin.Err)
	parse_key_u8 = |encoding, s| Bin.parse_u8(encoding, s)

	parse_key_i8 : Bin, Bin.In -> Try({ value : I8, rest : Bin.In }, Bin.Err)
	parse_key_i8 = |encoding, s| Bin.parse_i8(encoding, s)

	parse_key_u16 : Bin, Bin.In -> Try({ value : U16, rest : Bin.In }, Bin.Err)
	parse_key_u16 = |encoding, s| Bin.parse_u16(encoding, s)

	parse_key_i16 : Bin, Bin.In -> Try({ value : I16, rest : Bin.In }, Bin.Err)
	parse_key_i16 = |encoding, s| Bin.parse_i16(encoding, s)

	parse_key_u32 : Bin, Bin.In -> Try({ value : U32, rest : Bin.In }, Bin.Err)
	parse_key_u32 = |encoding, s| Bin.parse_u32(encoding, s)

	parse_key_i32 : Bin, Bin.In -> Try({ value : I32, rest : Bin.In }, Bin.Err)
	parse_key_i32 = |encoding, s| Bin.parse_i32(encoding, s)

	parse_key_u64 : Bin, Bin.In -> Try({ value : U64, rest : Bin.In }, Bin.Err)
	parse_key_u64 = |encoding, s| Bin.parse_u64(encoding, s)

	parse_key_i64 : Bin, Bin.In -> Try({ value : I64, rest : Bin.In }, Bin.Err)
	parse_key_i64 = |encoding, s| Bin.parse_i64(encoding, s)

	parse_key_u128 : Bin, Bin.In -> Try({ value : U128, rest : Bin.In }, Bin.Err)
	parse_key_u128 = |encoding, s| Bin.parse_u128(encoding, s)

	parse_key_i128 : Bin, Bin.In -> Try({ value : I128, rest : Bin.In }, Bin.Err)
	parse_key_i128 = |encoding, s| Bin.parse_i128(encoding, s)

	parse_key_dec : Bin, Bin.In -> Try({ value : Dec, rest : Bin.In }, Bin.Err)
	parse_key_dec = |encoding, s| Bin.parse_dec(encoding, s)

	parse_key_f32 : Bin, Bin.In -> Try({ value : F32, rest : Bin.In }, Bin.Err)
	parse_key_f32 = |encoding, s| Bin.parse_f32(encoding, s)

	parse_key_f64 : Bin, Bin.In -> Try({ value : F64, rest : Bin.In }, Bin.Err)
	parse_key_f64 = |encoding, s| Bin.parse_f64(encoding, s)

	# ---------------------------------------------------------------- encode

	encode_str : Str, List(U8) -> Try(List(U8), _never_fails)
	encode_str = |text, out| Ok(str_out(out, text))

	encode_bool : Bool, List(U8) -> Try(List(U8), _never_fails)
	encode_bool = |b, out| Ok(out.append(if (b) 1 else 0))

	encode_u8 : U8, List(U8) -> Try(List(U8), _never_fails)
	encode_u8 = |n, out| Ok(out.append(n))

	encode_i8 : I8, List(U8) -> Try(List(U8), _never_fails)
	encode_i8 = |n, out| Ok(out.append(n.to_u8_wrap()))

	encode_u16 : U16, List(U8) -> Try(List(U8), _never_fails)
	encode_u16 = |n, out| Ok(uint_out(out, n.to_u64(), 2))

	encode_i16 : I16, List(U8) -> Try(List(U8), _never_fails)
	encode_i16 = |n, out| Ok(uint_out(out, n.to_u16_wrap().to_u64(), 2))

	encode_u32 : U32, List(U8) -> Try(List(U8), _never_fails)
	encode_u32 = |n, out| Ok(uint_out(out, n.to_u64(), 4))

	encode_i32 : I32, List(U8) -> Try(List(U8), _never_fails)
	encode_i32 = |n, out| Ok(uint_out(out, n.to_u32_wrap().to_u64(), 4))

	encode_u64 : U64, List(U8) -> Try(List(U8), _never_fails)
	encode_u64 = |n, out| Ok(uint_out(out, n, 8))

	encode_i64 : I64, List(U8) -> Try(List(U8), _never_fails)
	encode_i64 = |n, out| Ok(uint_out(out, n.to_u64_wrap(), 8))

	encode_u128 : U128, List(U8) -> Try(List(U8), _never_fails)
	encode_u128 = |n, out| Ok(u128_out(out, n))

	encode_i128 : I128, List(U8) -> Try(List(U8), _never_fails)
	encode_i128 = |n, out| Ok(u128_out(out, n.to_u128_wrap()))

	encode_dec : Dec, List(U8) -> Try(List(U8), _never_fails)
	encode_dec = |n, out| Ok(u128_out(out, n.to_attos().to_u128_wrap()))

	encode_f32 : F32, List(U8) -> Try(List(U8), _never_fails)
	encode_f32 = |n, out| Ok(uint_out(out, n.to_bits().to_u64(), 4))

	encode_f64 : F64, List(U8) -> Try(List(U8), _never_fails)
	encode_f64 = |n, out| Ok(uint_out(out, n.to_bits(), 8))

	encode_list : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_list = |out, count, write_items| write_items(varint_out(out, count), |acc, write_item| write_item(acc))

	encode_tuple : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_tuple = |out, _count, write_items| write_items(out, |acc, write_item| write_item(acc))

	encode_record : List(U8), U64, (List(U8), (List(U8), Str, (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_record = |out, count, write_fields|
		write_fields(
			varint_out(out, count),
			|acc, name, write_value| {
				value = write_value([])?
				Ok(varint_out(str_out(acc, name), value.len()).concat(value))
			},
		)

	encode_tag : List(U8), Str, U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_tag = |out, tag, _count, write_payloads| write_payloads(str_out(out, tag), |acc, write_item| write_item(acc))

	encode_dict : List(U8), U64, (List(U8), (List(U8), (List(U8) -> Try(List(U8), err)), (List(U8) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)) -> Try(List(U8), err)
	encode_dict = |out, count, write_entries|
		write_entries(
			varint_out(out, count),
			|acc, write_key, write_value| {
				k = write_key(acc)?
				write_value(k)
			},
		)

	encode_key_str : Bin, Str, List(U8) -> Try(List(U8), _never_fails)
	encode_key_str = |_, key, out| Bin.encode_str(key, out)

	encode_key_bool : Bin, Bool, List(U8) -> Try(List(U8), _never_fails)
	encode_key_bool = |_, key, out| Bin.encode_bool(key, out)

	encode_key_u8 : Bin, U8, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u8 = |_, key, out| Bin.encode_u8(key, out)

	encode_key_i8 : Bin, I8, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i8 = |_, key, out| Bin.encode_i8(key, out)

	encode_key_u16 : Bin, U16, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u16 = |_, key, out| Bin.encode_u16(key, out)

	encode_key_i16 : Bin, I16, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i16 = |_, key, out| Bin.encode_i16(key, out)

	encode_key_u32 : Bin, U32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u32 = |_, key, out| Bin.encode_u32(key, out)

	encode_key_i32 : Bin, I32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i32 = |_, key, out| Bin.encode_i32(key, out)

	encode_key_u64 : Bin, U64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u64 = |_, key, out| Bin.encode_u64(key, out)

	encode_key_i64 : Bin, I64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i64 = |_, key, out| Bin.encode_i64(key, out)

	encode_key_u128 : Bin, U128, List(U8) -> Try(List(U8), _never_fails)
	encode_key_u128 = |_, key, out| Bin.encode_u128(key, out)

	encode_key_i128 : Bin, I128, List(U8) -> Try(List(U8), _never_fails)
	encode_key_i128 = |_, key, out| Bin.encode_i128(key, out)

	encode_key_dec : Bin, Dec, List(U8) -> Try(List(U8), _never_fails)
	encode_key_dec = |_, key, out| Bin.encode_dec(key, out)

	encode_key_f32 : Bin, F32, List(U8) -> Try(List(U8), _never_fails)
	encode_key_f32 = |_, key, out| Bin.encode_f32(key, out)

	encode_key_f64 : Bin, F64, List(U8) -> Try(List(U8), _never_fails)
	encode_key_f64 = |_, key, out| Bin.encode_f64(key, out)
}
