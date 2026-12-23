## `FormUrl`: `application/x-www-form-urlencoded` on the compiler's codec protocol
## (`encoder_for`, `parser_for`), as `Json` and `MsgPack` (the package roc-msgpack) are. A flat
## record, or a `Dict`, is a list of `key=value` pairs joined by `&`: the body of an HTML form
## post, and a URL's query.
## `Codec.form({})` is the `Codec` of it (media type `application/x-www-form-urlencoded`).
##
## | Type | Form |
## |---|---|
## | the top level | a record (field names are the keys), or a `Dict(Str, Str)` or `Dict(Str, List(Str))` (the keys are the dict's); any other type is refused |
## | `Str` | the text |
## | a number | its decimal text; `Dec` and floats as `to_str` (a `NaN` or an infinity is `Unencodable`) |
## | `Bool` | `true` or `false` |
## | a tag with no payload | its name |
## | a `List` or `Set` field | the key repeated, one pair per item in order; an empty list writes nothing |
## | a `Try(_, [Missing])` or `?:` field | absent when missing |
## | a nested record, a tuple, a list of lists, a tag with a payload | `Unencodable("form: nested")` |
##
## Names and values are percent-encoded (UTF-8 bytes as `%XX`, a space as `+`); both `+` and
## `%20` are read as a space. A pair with no `=` is the key with the empty value, and an empty
## segment (`a=1&&b=2`) is skipped. A key the record lacks is skipped. A key that repeats
## gives a `List` field every value in order, and a scalar field the last value. A required
## field that is absent is `InvalidForm("form: missing field NAME")`.
##
## ```roc
## FormUrl.encode({ q: "a b", tags: ["x", "y"] }) == Ok("q=a+b&tags=x&tags=y".to_utf8())
## ```
FormUrl := [FormUrl].{

	## `InvalidForm(reason)`: the bytes are not a value of the type.
	Err : [InvalidForm(Str)]

	## `Unencodable(reason)`: the value has no form.
	EncodeErr : [Unencodable(Str)]

	## The pairs of one key, in order.
	Group : { key : Str, values : List(Str) }

	## The reader's cursor: the keys with their values, the next key, the current field's key and
	## values, the next value of a list, and how deep it is (0 top, 1 a field's value, 2 an item).
	In : { groups : List(FormUrl.Group), at : U64, key : Str, vals : List(Str), vi : U64, depth : U8 }

	## The writer's state: the bytes so far, the key of the field being written, and how deep it
	## is (0 top, 1 a field's value, 2 an item of a list).
	Out : { out : List(U8), key : Str, depth : U8 }

	## Names the requirement that a value can be written as a form.
	a.Encodable(err) :
		where [
			a.encoder_for : FormUrl -> (a, FormUrl.Out -> Try(FormUrl.Out, err)),
		]

	## Names the requirement that a value can be read from a form.
	a.Parseable(errs) :
		where [
			a.parser_for : FormUrl -> (FormUrl.In -> Try({ value : a, rest : FormUrl.In }, errs)),
		]

	## The form of `value`, or why it has none.
	encode : a -> Try(List(U8), FormUrl.EncodeErr) where [a.Encodable(FormUrl.EncodeErr)]
	encode = |value| {
		Shape : a
		enc = Shape.encoder_for(FormUrl.FormUrl)
		r = enc(value, { out: [], key: "", depth: 0 })?
		Ok(r.out)
	}

	## The value in `bytes`: pairs split at `&` and `=`, percent-decoded, then read as the type.
	parse : List(U8) -> Try(a, FormUrl.Err) where [a.Parseable(FormUrl.Err)]
	parse = |bytes| {
		Shape : a
		groups = groups_of(bytes)?
		p = Shape.parser_for(FormUrl.FormUrl)
		r = p({ groups, at: 0, key: "", vals: [], vi: 0, depth: 0 })?
		Ok(r.value)
	}

	# ---------------------------------------------------------------- reading the bytes

	hex_digit : U8 -> Try(U8, [NotHex])
	hex_digit = |b|
		if b >= '0' and b <= '9' {
			Ok(b - '0')
		} else if b >= 'A' and b <= 'F' {
			Ok(b - 'A' + 10)
		} else if b >= 'a' and b <= 'f' {
			Ok(b - 'a' + 10)
		} else {
			Err(NotHex)
		}

	## `+` is a space, `%XX` a byte; the bytes are UTF-8.
	unescape : List(U8) -> Try(Str, FormUrl.Err)
	unescape = |raw| {
		var $out = []
		var $i = 0.U64
		while $i < raw.len() {
			b = raw.get($i) ?? 0
			if b == '+' {
				$out = $out.append(' ')
				$i = $i + 1
			} else if b == '%' {
				hi = hex_digit(raw.get($i + 1) ?? 0)
				lo = hex_digit(raw.get($i + 2) ?? 0)
				match (hi, lo) {
					(Ok(h), Ok(l)) => {
						$out = $out.append(h * 16 + l)
						$i = $i + 3
					}
					_ => {
						return Err(InvalidForm("form: bad percent escape"))
					}
				}
			} else {
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8($out).map_err(|_| InvalidForm("form: not UTF-8"))
	}

	## The pairs of the bytes, grouped by key in order of first appearance.
	groups_of : List(U8) -> Try(List(FormUrl.Group), FormUrl.Err)
	groups_of = |bytes| {
		var $groups = []
		for seg in bytes.split_on('&') {
			if !seg.is_empty() {
				parts = match seg.split_first('=') {
					Ok({ before, after }) => (before, after)
					Err(NotFound) => (seg, [])
				}
				key = unescape(parts.0)?
				value = unescape(parts.1)?
				match $groups.find_first_index(|g| g.key == key) {
					Ok(i) => {
						g = $groups.get(i) ?? { key, values: [] }
						$groups = $groups.set(i, { key, values: g.values.append(value) }) ?? $groups
					}
					Err(NotFound) => {
						$groups = $groups.append({ key, values: [value] })
					}
				}
			}
		}
		Ok($groups)
	}

	# ---------------------------------------------------------------- writing the bytes

	## `%XX` for every byte but letters, digits and `*-._`; a space is `+`.
	escape : List(U8), Str -> List(U8)
	escape = |out, text| {
		hex = "0123456789ABCDEF".to_utf8()
		var $o = out
		for b in text.to_utf8() {
			if (b >= '0' and b <= '9') or (b >= 'A' and b <= 'Z') or (b >= 'a' and b <= 'z') or b == '*' or b == '-' or b == '.' or b == '_' {
				$o = $o.append(b)
			} else if b == ' ' {
				$o = $o.append('+')
			} else {
				$o = $o.append('%').append(hex.get(b.shr_zf_wrap(4).to_u64()) ?? '0').append(hex.get(b.bitwise_and(15).to_u64()) ?? '0')
			}
		}
		$o
	}

	## One `key=value` pair at the end of the bytes.
	emit : FormUrl.Out, Str -> Try(FormUrl.Out, FormUrl.EncodeErr)
	emit = |w, value|
		if w.depth == 0 {
			Err(Unencodable("form: not a record or Dict"))
		} else {
			start = if (w.out.is_empty()) w.out else w.out.append('&')
			Ok({ out: escape(escape(start, w.key).append('='), value), key: w.key, depth: w.depth })
		}

	nested : Try(FormUrl.Out, FormUrl.EncodeErr)
	nested = Err(Unencodable("form: nested"))

	# ---------------------------------------------------------------- reading values

	rename_field : FormUrl, Str -> Str
	rename_field = |_, name| name

	missing_field : FormUrl, Str -> FormUrl.Err
	missing_field = |_, name| InvalidForm("form: missing field ${name}")

	invalid_value : FormUrl, FormUrl.In -> FormUrl.Err
	invalid_value = |_, s| InvalidForm("form: invalid value of ${s.key}")

	## The text of the value at the cursor: the next item of a list, else the last of the key's values.
	scalar_in : FormUrl.In -> Try({ text : Str, rest : FormUrl.In }, FormUrl.Err)
	scalar_in = |s|
		if s.depth == 0 {
			Err(InvalidForm("form: not a record or Dict"))
		} else if s.depth == 2 {
			match s.vals.get(s.vi) {
				Ok(text) => Ok({ text, rest: { ..s, vi: s.vi + 1 } })
				Err(_) => Err(InvalidForm("form: ${s.key}: no more values"))
			}
		} else {
			match s.vals.last() {
				Ok(text) => Ok({ text, rest: s })
				Err(_) => Err(InvalidForm("form: ${s.key}: no value"))
			}
		}

	num_in : FormUrl.In, (Str -> Try(n, [BadNumStr])) -> Try({ value : n, rest : FormUrl.In }, FormUrl.Err)
	num_in = |s, from_str| {
		t = scalar_in(s)?
		v = from_str(t.text) ? |_| InvalidForm("form: ${s.key}: not a number")
		Ok({ value: v, rest: t.rest })
	}

	bool_of : Str -> Try(Bool, [NotBool])
	bool_of = |text|
		if text == "true" {
			Ok(Bool.True)
		} else if text == "false" {
			Ok(Bool.False)
		} else {
			Err(NotBool)
		}

	parse_str : FormUrl, FormUrl.In -> Try({ value : Str, rest : FormUrl.In }, FormUrl.Err)
	parse_str = |_, s| {
		t = scalar_in(s)?
		Ok({ value: t.text, rest: t.rest })
	}

	parse_bool : FormUrl, FormUrl.In -> Try({ value : Bool, rest : FormUrl.In }, FormUrl.Err)
	parse_bool = |_, s| {
		t = scalar_in(s)?
		v = bool_of(t.text) ? |_| InvalidForm("form: ${s.key}: not true or false")
		Ok({ value: v, rest: t.rest })
	}

	parse_u8 : FormUrl, FormUrl.In -> Try({ value : U8, rest : FormUrl.In }, FormUrl.Err)
	parse_u8 = |_, s| num_in(s, U8.from_str)

	parse_i8 : FormUrl, FormUrl.In -> Try({ value : I8, rest : FormUrl.In }, FormUrl.Err)
	parse_i8 = |_, s| num_in(s, I8.from_str)

	parse_u16 : FormUrl, FormUrl.In -> Try({ value : U16, rest : FormUrl.In }, FormUrl.Err)
	parse_u16 = |_, s| num_in(s, U16.from_str)

	parse_i16 : FormUrl, FormUrl.In -> Try({ value : I16, rest : FormUrl.In }, FormUrl.Err)
	parse_i16 = |_, s| num_in(s, I16.from_str)

	parse_u32 : FormUrl, FormUrl.In -> Try({ value : U32, rest : FormUrl.In }, FormUrl.Err)
	parse_u32 = |_, s| num_in(s, U32.from_str)

	parse_i32 : FormUrl, FormUrl.In -> Try({ value : I32, rest : FormUrl.In }, FormUrl.Err)
	parse_i32 = |_, s| num_in(s, I32.from_str)

	parse_u64 : FormUrl, FormUrl.In -> Try({ value : U64, rest : FormUrl.In }, FormUrl.Err)
	parse_u64 = |_, s| num_in(s, U64.from_str)

	parse_i64 : FormUrl, FormUrl.In -> Try({ value : I64, rest : FormUrl.In }, FormUrl.Err)
	parse_i64 = |_, s| num_in(s, I64.from_str)

	parse_u128 : FormUrl, FormUrl.In -> Try({ value : U128, rest : FormUrl.In }, FormUrl.Err)
	parse_u128 = |_, s| num_in(s, U128.from_str)

	parse_i128 : FormUrl, FormUrl.In -> Try({ value : I128, rest : FormUrl.In }, FormUrl.Err)
	parse_i128 = |_, s| num_in(s, I128.from_str)

	parse_dec : FormUrl, FormUrl.In -> Try({ value : Dec, rest : FormUrl.In }, FormUrl.Err)
	parse_dec = |_, s| num_in(s, Dec.from_str)

	parse_f32 : FormUrl, FormUrl.In -> Try({ value : F32, rest : FormUrl.In }, FormUrl.Err)
	parse_f32 = |_, s| num_in(s, F32.from_str)

	parse_f64 : FormUrl, FormUrl.In -> Try({ value : F64, rest : FormUrl.In }, FormUrl.Err)
	parse_f64 = |_, s| num_in(s, F64.from_str)

	# ---------------------------------------------------------------- reading containers

	parse_record_start : FormUrl, FormUrl.In -> Try([Counted({ len : U64, rest : FormUrl.In }), Uncounted(FormUrl.In)], FormUrl.Err)
	parse_record_start = |_, s|
		if s.depth == 0 {
			Ok(Uncounted(s))
		} else {
			Err(InvalidForm("form: nested"))
		}

	parse_record_field : FormUrl,
	Encoding.FieldName.FieldNames(_shape),
	FormUrl.In -> Try(
		[
			Field({ field : Encoding.FieldName(_shape), rest : FormUrl.In }),
			TryField({ name : Str, rest : FormUrl.In }),
			TryFieldCaseless({ name : Str, rest : FormUrl.In }),
			Continue(FormUrl.In),
			Done(FormUrl.In),
		],
		FormUrl.Err,
	)
	parse_record_field = |_, _, s|
		match s.groups.get(s.at) {
			Ok(g) => Ok(TryField({ name: g.key, rest: { ..s, at: s.at + 1, key: g.key, vals: g.values, vi: 0, depth: 1 } }))
			Err(_) => Ok(Done(s))
		}

	parse_record_after_field : FormUrl, FormUrl.In -> Try([Continue(FormUrl.In), Done(FormUrl.In)], FormUrl.Err)
	parse_record_after_field = |_, s| Ok(Continue(s))

	skip_record_field : FormUrl, FormUrl.In -> Try(FormUrl.In, FormUrl.Err)
	skip_record_field = |_, s| Ok(s)

	parse_list_start : FormUrl, FormUrl.In -> Try([Counted({ len : U64, rest : FormUrl.In }), Uncounted(FormUrl.In)], FormUrl.Err)
	parse_list_start = |_, s|
		if s.depth == 1 {
			Ok(Counted({ len: s.vals.len(), rest: { ..s, vi: 0, depth: 2 } }))
		} else if s.depth == 0 {
			Err(InvalidForm("form: not a record or Dict"))
		} else {
			Err(InvalidForm("form: nested"))
		}

	# A counted list never asks for these.
	parse_list_next : FormUrl, FormUrl.In -> Try([Item(FormUrl.In), Done(FormUrl.In)], FormUrl.Err)
	parse_list_next = |_, _| Err(InvalidForm("form: nested"))

	parse_list_after_item : FormUrl, FormUrl.In -> Try([Continue(FormUrl.In), Done(FormUrl.In)], FormUrl.Err)
	parse_list_after_item = |_, _| Err(InvalidForm("form: nested"))

	parse_tuple_start : FormUrl, FormUrl.In, U64 -> Try(FormUrl.In, FormUrl.Err)
	parse_tuple_start = |_, _, _| Err(InvalidForm("form: nested"))

	parse_tuple_next : FormUrl, FormUrl.In, U64, U64 -> Try(FormUrl.In, FormUrl.Err)
	parse_tuple_next = |_, _, _, _| Err(InvalidForm("form: nested"))

	parse_tuple_end : FormUrl, FormUrl.In, U64 -> Try(FormUrl.In, FormUrl.Err)
	parse_tuple_end = |_, _, _| Err(InvalidForm("form: nested"))

	parse_tag_union : FormUrl, Encoding.ParseTagUnionSpec(a, FormUrl, FormUrl.In, FormUrl.Err), FormUrl.In -> Try({ value : a, rest : FormUrl.In }, FormUrl.Err)
	parse_tag_union = |encoding, spec, s| {
		t = scalar_in(s)?
		Encoding.ParseTagUnionSpec.parse(
			spec,
			{
				tag: t.text,
				encoding,
				state: t.rest,
				start_payloads: |st, n| if (n > 0) Err(InvalidForm("form: nested")) else Ok(st),
				next_payload: |st, _, _| Ok(st),
				finish_payloads: |st, _| Ok(st),
				missing: InvalidForm("form: ${s.key}: unknown value ${t.text}"),
			},
		)
	}

	parse_dict_start : FormUrl, FormUrl.In -> Try([Counted({ len : U64, rest : FormUrl.In }), Uncounted(FormUrl.In)], FormUrl.Err)
	parse_dict_start = |_, s|
		if s.depth == 0 {
			Ok(Counted({ len: s.groups.len(), rest: s }))
		} else {
			Err(InvalidForm("form: nested"))
		}

	# A counted dict never asks for this.
	parse_dict_next : FormUrl, FormUrl.In -> Try([Entry(FormUrl.In), Done(FormUrl.In)], FormUrl.Err)
	parse_dict_next = |_, _| Err(InvalidForm("form: nested"))

	parse_dict_after_key : FormUrl, FormUrl.In -> Try(FormUrl.In, FormUrl.Err)
	parse_dict_after_key = |_, s| Ok(s)

	parse_dict_after_entry : FormUrl, FormUrl.In -> Try([Continue(FormUrl.In), Done(FormUrl.In)], FormUrl.Err)
	parse_dict_after_entry = |_, s| Ok(Continue(s))

	## The next key of a dict, and the cursor on its values.
	key_in : FormUrl.In -> Try({ text : Str, rest : FormUrl.In }, FormUrl.Err)
	key_in = |s|
		match s.groups.get(s.at) {
			Ok(g) => Ok({ text: g.key, rest: { ..s, at: s.at + 1, key: g.key, vals: g.values, vi: 0, depth: 1 } })
			Err(_) => Err(InvalidForm("form: no more keys"))
		}

	key_num_in : FormUrl.In, (Str -> Try(n, [BadNumStr])) -> Try({ value : n, rest : FormUrl.In }, FormUrl.Err)
	key_num_in = |s, from_str| {
		t = key_in(s)?
		v = from_str(t.text) ? |_| InvalidForm("form: ${t.text}: not a number")
		Ok({ value: v, rest: t.rest })
	}

	parse_key_str : FormUrl, FormUrl.In -> Try({ value : Str, rest : FormUrl.In }, FormUrl.Err)
	parse_key_str = |_, s| {
		t = key_in(s)?
		Ok({ value: t.text, rest: t.rest })
	}

	parse_key_bool : FormUrl, FormUrl.In -> Try({ value : Bool, rest : FormUrl.In }, FormUrl.Err)
	parse_key_bool = |_, s| {
		t = key_in(s)?
		v = bool_of(t.text) ? |_| InvalidForm("form: ${t.text}: not true or false")
		Ok({ value: v, rest: t.rest })
	}

	parse_key_u8 : FormUrl, FormUrl.In -> Try({ value : U8, rest : FormUrl.In }, FormUrl.Err)
	parse_key_u8 = |_, s| key_num_in(s, U8.from_str)

	parse_key_i8 : FormUrl, FormUrl.In -> Try({ value : I8, rest : FormUrl.In }, FormUrl.Err)
	parse_key_i8 = |_, s| key_num_in(s, I8.from_str)

	parse_key_u16 : FormUrl, FormUrl.In -> Try({ value : U16, rest : FormUrl.In }, FormUrl.Err)
	parse_key_u16 = |_, s| key_num_in(s, U16.from_str)

	parse_key_i16 : FormUrl, FormUrl.In -> Try({ value : I16, rest : FormUrl.In }, FormUrl.Err)
	parse_key_i16 = |_, s| key_num_in(s, I16.from_str)

	parse_key_u32 : FormUrl, FormUrl.In -> Try({ value : U32, rest : FormUrl.In }, FormUrl.Err)
	parse_key_u32 = |_, s| key_num_in(s, U32.from_str)

	parse_key_i32 : FormUrl, FormUrl.In -> Try({ value : I32, rest : FormUrl.In }, FormUrl.Err)
	parse_key_i32 = |_, s| key_num_in(s, I32.from_str)

	parse_key_u64 : FormUrl, FormUrl.In -> Try({ value : U64, rest : FormUrl.In }, FormUrl.Err)
	parse_key_u64 = |_, s| key_num_in(s, U64.from_str)

	parse_key_i64 : FormUrl, FormUrl.In -> Try({ value : I64, rest : FormUrl.In }, FormUrl.Err)
	parse_key_i64 = |_, s| key_num_in(s, I64.from_str)

	parse_key_u128 : FormUrl, FormUrl.In -> Try({ value : U128, rest : FormUrl.In }, FormUrl.Err)
	parse_key_u128 = |_, s| key_num_in(s, U128.from_str)

	parse_key_i128 : FormUrl, FormUrl.In -> Try({ value : I128, rest : FormUrl.In }, FormUrl.Err)
	parse_key_i128 = |_, s| key_num_in(s, I128.from_str)

	parse_key_dec : FormUrl, FormUrl.In -> Try({ value : Dec, rest : FormUrl.In }, FormUrl.Err)
	parse_key_dec = |_, s| key_num_in(s, Dec.from_str)

	parse_key_f32 : FormUrl, FormUrl.In -> Try({ value : F32, rest : FormUrl.In }, FormUrl.Err)
	parse_key_f32 = |_, s| key_num_in(s, F32.from_str)

	parse_key_f64 : FormUrl, FormUrl.In -> Try({ value : F64, rest : FormUrl.In }, FormUrl.Err)
	parse_key_f64 = |_, s| key_num_in(s, F64.from_str)

	# ---------------------------------------------------------------- writing values

	encode_str : Str, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_str = |text, w| emit(w, text)

	encode_bool : Bool, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_bool = |b, w| emit(w, if (b) "true" else "false")

	encode_u8 : U8, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_u8 = |n, w| emit(w, n.to_str())

	encode_i8 : I8, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_i8 = |n, w| emit(w, n.to_str())

	encode_u16 : U16, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_u16 = |n, w| emit(w, n.to_str())

	encode_i16 : I16, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_i16 = |n, w| emit(w, n.to_str())

	encode_u32 : U32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_u32 = |n, w| emit(w, n.to_str())

	encode_i32 : I32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_i32 = |n, w| emit(w, n.to_str())

	encode_u64 : U64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_u64 = |n, w| emit(w, n.to_str())

	encode_i64 : I64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_i64 = |n, w| emit(w, n.to_str())

	encode_u128 : U128, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_u128 = |n, w| emit(w, n.to_str())

	encode_i128 : I128, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_i128 = |n, w| emit(w, n.to_str())

	encode_dec : Dec, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_dec = |n, w| emit(w, n.to_str())

	encode_f32 : F32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_f32 = |n, w|
		if n.is_nan() or n.is_infinite() {
			Err(Unencodable("form: NaN or infinity"))
		} else {
			emit(w, n.to_str())
		}

	encode_f64 : F64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_f64 = |n, w|
		if n.is_nan() or n.is_infinite() {
			Err(Unencodable("form: NaN or infinity"))
		} else {
			emit(w, n.to_str())
		}

	# ---------------------------------------------------------------- writing containers

	encode_record : FormUrl.Out, U64, (FormUrl.Out, (FormUrl.Out, Str, (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_record = |w, _count, write_fields|
		if w.depth == 0 {
			write_fields(
				w,
				|acc, name, write_value| {
					v = write_value({ ..acc, key: name, depth: 1 })?
					Ok({ ..v, key: "", depth: 0 })
				},
			)
		} else {
			nested
		}

	## A list field is the key once per item.
	encode_list : FormUrl.Out, U64, (FormUrl.Out, (FormUrl.Out, (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_list = |w, _count, write_items|
		if w.depth == 1 {
			write_items(
				w,
				|acc, write_item| {
					v = write_item({ ..acc, depth: 2 })?
					Ok({ ..v, depth: 1 })
				},
			)
		} else if w.depth == 0 {
			Err(Unencodable("form: not a record or Dict"))
		} else {
			nested
		}

	encode_tuple : FormUrl.Out, U64, (FormUrl.Out, (FormUrl.Out, (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_tuple = |_, _, _| nested

	## A tag with no payload is its name.
	encode_tag : FormUrl.Out, Str, U64, (FormUrl.Out, (FormUrl.Out, (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_tag = |w, tag, count, _| if (count == 0) emit(w, tag) else nested

	## A dict is one pair per entry: its keys are the form's keys.
	encode_dict : FormUrl.Out, U64, (FormUrl.Out, (FormUrl.Out, (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)), (FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)) -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_dict = |w, _count, write_entries|
		if w.depth == 0 {
			write_entries(
				w,
				|acc, write_key, write_value| {
					k = write_key({ ..acc, depth: 1 })?
					v = write_value(k)?
					Ok({ ..v, key: "", depth: 0 })
				},
			)
		} else {
			nested
		}

	## A key sets the key of the pair its value writes.
	encode_key_str : FormUrl, Str, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_str = |_, key, w| Ok({ ..w, key })

	encode_key_bool : FormUrl, Bool, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_bool = |_, key, w| Ok({ ..w, key: if (key) "true" else "false" })

	encode_key_u8 : FormUrl, U8, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_u8 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_i8 : FormUrl, I8, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_i8 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_u16 : FormUrl, U16, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_u16 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_i16 : FormUrl, I16, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_i16 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_u32 : FormUrl, U32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_u32 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_i32 : FormUrl, I32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_i32 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_u64 : FormUrl, U64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_u64 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_i64 : FormUrl, I64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_i64 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_u128 : FormUrl, U128, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_u128 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_i128 : FormUrl, I128, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_i128 = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_dec : FormUrl, Dec, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_dec = |_, key, w| Ok({ ..w, key: key.to_str() })

	encode_key_f32 : FormUrl, F32, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_f32 = |_, key, w|
		if key.is_nan() or key.is_infinite() {
			Err(Unencodable("form: NaN or infinity"))
		} else {
			Ok({ ..w, key: key.to_str() })
		}

	encode_key_f64 : FormUrl, F64, FormUrl.Out -> Try(FormUrl.Out, FormUrl.EncodeErr)
	encode_key_f64 = |_, key, w|
		if key.is_nan() or key.is_infinite() {
			Err(Unencodable("form: NaN or infinity"))
		} else {
			Ok({ ..w, key: key.to_str() })
		}
}
