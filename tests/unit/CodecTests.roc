import core.Codec

## `Codec` (packages/core/Codec.roc): each constructor's bytes, media type and text flag, the
## round trip, the failures with their reasons, `or_older` and `map`.
CodecTests :: [].{}

Rec : { laps : List(I64), name : Str, mode : [Idle, Run(U64)], on : Bool }

rec : Rec
rec = { laps: [1, -2], name: "a", mode: Run(3), on: Bool.True }

# ------------------------------------------------------------------ json

expect {
	c : Codec(Rec)
	c = Codec.json({})
	c.encode(rec).map_ok(Str.from_utf8_lossy) == Ok("{\"laps\":[1,-2],\"mode\":{\"Run\":3},\"name\":\"a\",\"on\":true}")
}

expect {
	c : Codec(Rec)
	c = Codec.json({})
	c.decode(c.encode(rec) ?? []) == Ok(rec)
}

expect {
	c : Codec(I64)
	c = Codec.json({})
	c.media_type == "application/json" and c.text
}

# JSON has no NaN: the reason is kept.
expect {
	c : Codec(F64)
	c = Codec.json({})
	match c.encode(F64.nan) {
		Err(Unencodable(why)) => !why.is_empty()
		Ok(_) => Bool.False
	}
}

expect {
	c : Codec(F64)
	c = Codec.json({})
	c.encode(1.5) == Ok("1.5".to_utf8())
}

# A wrapper takes `Codec.json({})` as written, repeating both halves of its `where` clause
# (fetch's `.json(v)`), or leaves the signature to inference.
json_body : a -> Try(List(U8), [Unencodable(Str)]) where [a.Json.Encodable(err), a.Json.Parseable([InvalidJson(Str)])]
json_body = |v| Codec.json({}).encode(v)

json_body_inferred = |v| Codec.json({}).encode(v)

expect json_body(rec) == Codec.json({}).encode(rec) and json_body([1.U8, 2]) == Ok("[1,2]".to_utf8()) and json_body_inferred(Bool.True) == Ok("true".to_utf8())

# Not JSON, not UTF-8, not the type.
expect {
	c : Codec(Rec)
	c = Codec.json({})
	c.decode("{".to_utf8()).is_err() and c.decode([0xFF, 0xFE]) == Err(Invalid("not UTF-8")) and c.decode("[]".to_utf8()).is_err()
}

# ------------------------------------------------------------------ msgpack

# Lists nested 129 deep in a field that the type does not have: the decode ends with an error, and
# does not go down as deep as the bytes say (roc-msgpack 0.2.0).
expect {
	c = Codec.msgpack({})
	deep = |n| [0x82, 0xA1, 0x61, 5, 0xA1, 0x62].concat(List.repeat(0x91, n)).append(0)
	ok = c.decode(deep(100)).map_ok(|r| r.a) == Ok(5.I64)
	ok and c.decode(deep(129)).is_err()
}

expect {
	c : Codec(Rec)
	c = Codec.msgpack({})
	c.decode(c.encode(rec) ?? []) == Ok(rec)
}

expect {
	c : Codec(I64)
	c = Codec.msgpack({})
	c.encode(-1) == Ok([0xFF]) and c.media_type == "application/msgpack" and !c.text
}

# The record is a MessagePack map of its field names, as any MessagePack reader sees it.
expect {
	c : Codec({ n : U8 })
	c = Codec.msgpack({})
	c.encode({ n: 5 }) == Ok([0x81, 0xA1, 0x6E, 0x05])
}

# The reason names the byte, or the missing field.
expect {
	c : Codec(I64)
	c = Codec.msgpack({})
	c.decode([0xD3, 1, 2]) == Err(Invalid("msgpack: invalid at byte 1")) and c.decode([]) == Err(Invalid("msgpack: invalid at byte 0"))
}

expect {
	c : Codec({ a : U8, b : U8 })
	c = Codec.msgpack({})
	c.decode([0x81, 0xA1, 0x61, 5]) == Err(Invalid("msgpack: missing field"))
}

# The bytes that boink 0.0.7 stored for a record with an absent field: the header counts it too.
expect {
	c : Codec({ a : U8, z : Try(U8, [Missing]), w ?: U8 })
	c = Codec.msgpack({})
	c.decode([0x83, 0xA1, 0x61, 0x01]) == Ok({ a: 1, z: Err(Missing) }) and c.encode({ a: 1, z: Err(Missing) }) == Ok([0x81, 0xA1, 0x61, 0x01])
}

expect {
	c : Codec(List({ p : { a : U8, z : Try(U8, [Missing]) }, x : U8 }))
	c = Codec.msgpack({})
	c.decode([0x91, 0x82, 0xA1, 0x70, 0x82, 0xA1, 0x61, 0x02, 0xA1, 0x78, 0x03]) == Ok([{ p: { a: 2, z: Err(Missing) }, x: 3 }])
}

# Bytes that 0.0.7 could not write stay errors: a header above the declared count.
expect {
	c : Codec({ a : U8, z : Try(U8, [Missing]) })
	c = Codec.msgpack({})
	c.decode([0x83, 0xA1, 0x61, 0x01]) == Err(Invalid("msgpack: invalid at byte 4"))
}

# ------------------------------------------------------------------ text and bytes

expect {
	c = Codec.text
	c.encode("héllo") == Ok("héllo".to_utf8()) and c.decode("héllo".to_utf8()) == Ok("héllo") and c.media_type == "text/plain; charset=utf-8" and c.text
}

expect Codec.text.decode([0xFF]) == Err(Invalid("not UTF-8"))

expect {
	c = Codec.bytes("image/png")
	c.encode([1, 2, 255]) == Ok([1, 2, 255]) and c.decode([0, 9]) == Ok([0, 9]) and c.media_type == "image/png" and !c.text
}

# ------------------------------------------------------------------ or_older

OldPrefs : { dark : Bool }

Prefs : { dark : Bool, size : U64 }

upgrade : OldPrefs -> Prefs
upgrade = |old| { dark: old.dark, size: 12 }

prefs : Codec(Prefs)
prefs = Codec.json({}).or_older(Codec.json({}), upgrade)

# The new form reads as it is; the old form is read and upgraded; writing is the new form.
expect prefs.decode("{\"dark\":true,\"size\":3}".to_utf8()) == Ok({ dark: Bool.True, size: 3 })

expect prefs.decode("{\"dark\":true}".to_utf8()) == Ok({ dark: Bool.True, size: 12 })

expect {
	v : Prefs
	v = { dark: Bool.False, size: 1 }
	prefs.encode(v) == Ok("{\"dark\":false,\"size\":1}".to_utf8())
}

expect prefs.media_type == "application/json" and prefs.text

# Neither reads: the error is the current codec's, not the older one's.
expect {
	new : Codec(Prefs)
	new = Codec.json({})
	older : Codec(OldPrefs)
	older = Codec.msgpack({})
	bytes = "{\"size\":3}".to_utf8()
	c = new.or_older(older, upgrade)
	c.decode(bytes).is_err() and c.decode(bytes) == new.decode(bytes) and c.decode(bytes) != older.decode(bytes).map_ok(upgrade)
}

# MessagePack carries no version: the old record (no `size`) still reads as the new one when
# the new reader's field is optional-by-`or_older`, and the next write is the new form.
expect {
	mp_new : Codec(Prefs)
	mp_new = Codec.msgpack({})
	mp_old : Codec(OldPrefs)
	mp_old = Codec.msgpack({})
	c = mp_new.or_older(mp_old, upgrade)
	old_bytes = mp_old.encode({ dark: Bool.True }) ?? []
	new_bytes = mp_new.encode({ dark: Bool.True, size: 3 }) ?? []
	c.decode(old_bytes) == Ok({ dark: Bool.True, size: 12 }) and c.decode(new_bytes) == Ok({ dark: Bool.True, size: 3 }) and c.encode({ dark: Bool.True, size: 3 }) == Ok(new_bytes) and mp_new.decode(old_bytes).is_err()
}

# A chain: the third form reads through two upgrades.
expect {
	v3 : Codec(Prefs)
	v3 = Codec.json({})
	v2 : Codec(OldPrefs)
	v2 = Codec.json({})
	v1 : Codec(Bool)
	v1 = Codec.json({})
	c = v3.or_older(v2, upgrade).or_older(v1, |dark| { dark, size: 7 })
	c.decode("true".to_utf8()) == Ok({ dark: Bool.True, size: 7 }) and c.decode("{\"dark\":false}".to_utf8()) == Ok({ dark: Bool.False, size: 12 })
}

# ------------------------------------------------------------------ map

Celsius := { tenths : I64 }.{
	from_tenths : I64 -> Celsius
	from_tenths = |tenths| Celsius.{ tenths }

	tenths_of : Celsius -> I64
	tenths_of = |c| c.tenths
}

expect {
	c : Codec(Celsius)
	c = Codec.msgpack({}).map(Celsius.from_tenths, Celsius.tenths_of)
	t = Celsius.from_tenths(-215)
	c.encode(t) == Codec.msgpack({}).encode(-215.I64) and c.decode(c.encode(t) ?? []).map_ok(Celsius.tenths_of) == Ok(-215) and c.media_type == "application/msgpack" and !c.text
}

# A failure of the inner codec comes through.
expect {
	c : Codec(Celsius)
	c = Codec.msgpack({}).map(Celsius.from_tenths, Celsius.tenths_of)
	c.decode([]).is_err()
}

# No name of a payload field meets the name of its tag: the tag is a key of its own in JSON, and the first
# item of an array in MessagePack.
Mark : [A({ kind : Str, tag : Str, type : Str, value : Str }), B({ kind : [A({ kind : U64 }), C] }), C]
Marks : { arbitrary_field : List(Mark), kind : Str }

marks : Marks
marks = { arbitrary_field: [A({ kind: "B", tag: "C", type: "A", value: "v" }), B({ kind: A({ kind: 3 }) }), B({ kind: C }), C], kind: "A" }

expect {
	c : Codec(Marks)
	c = Codec.json({})
	json = "{\"arbitrary_field\":[{\"A\":{\"kind\":\"B\",\"tag\":\"C\",\"type\":\"A\",\"value\":\"v\"}},{\"B\":{\"kind\":{\"A\":{\"kind\":3}}}},{\"B\":{\"kind\":\"C\"}},\"C\"],\"kind\":\"A\"}"
	c.encode(marks) == Ok(json.to_utf8()) and c.decode(json.to_utf8()) == Ok(marks)
}

expect {
	c : Codec(Marks)
	c = Codec.msgpack({})
	c.decode(c.encode(marks) ?? []) == Ok(marks)
}
