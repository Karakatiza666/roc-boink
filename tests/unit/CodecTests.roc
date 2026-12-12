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

# ------------------------------------------------------------------ bin

expect {
	c : Codec(Rec)
	c = Codec.bin({})
	c.decode(c.encode(rec) ?? []) == Ok(rec)
}

expect {
	c : Codec(I64)
	c = Codec.bin({})
	c.encode(-1) == Ok([0xB1, 255, 255, 255, 255, 255, 255, 255, 255]) and c.media_type == "application/x-boink-bin" and !c.text
}

# The reason names the byte or the field.
expect {
	c : Codec(I64)
	c = Codec.bin({})
	c.decode([0xB1, 1, 2]) == Err(Invalid("bin: invalid at byte 1")) and c.decode([]) == Err(Invalid("bin: invalid at byte 0"))
}

expect {
	c : Codec({ a : U8, b : U8 })
	c = Codec.bin({})
	c.decode([0xB1, 1, 1, 0x61, 1, 5]) == Err(Invalid("bin: missing field b"))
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
	older = Codec.bin({})
	bytes = "{\"size\":3}".to_utf8()
	c = new.or_older(older, upgrade)
	c.decode(bytes).is_err() and c.decode(bytes) == new.decode(bytes) and c.decode(bytes) != older.decode(bytes).map_ok(upgrade)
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
	c = Codec.bin({}).map(Celsius.from_tenths, Celsius.tenths_of)
	t = Celsius.from_tenths(-215)
	c.encode(t) == Codec.bin({}).encode(-215.I64) and c.decode(c.encode(t) ?? []).map_ok(Celsius.tenths_of) == Ok(-215) and c.media_type == "application/x-boink-bin" and !c.text
}

# A failure of the inner codec comes through.
expect {
	c : Codec(Celsius)
	c = Codec.bin({}).map(Celsius.from_tenths, Celsius.tenths_of)
	c.decode([]).is_err()
}
