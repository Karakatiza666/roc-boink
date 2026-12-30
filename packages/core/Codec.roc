import msgpack.MsgPack
import FormUrl
import MsgPackLimit

## `Codec(a)`: how a value of type `a` becomes bytes and comes back, as one value that
## storage (`Stored`), HTTP bodies and replies (fetch) and forms take. The format is chosen
## where the `Codec` is made, once for an app: `Codec.json({})` (readable, the format of
## HTTP APIs), `Codec.msgpack({})` (MessagePack: compact, exact for `I64`, `U64` and `Dec`), `Codec.text`
## (a `Str` as it is), `Codec.bytes(media_type)` (raw bytes), `Codec.form({})` (a flat record
## as `application/x-www-form-urlencoded`).
##
## A codec is derived from the type: a record, tuple, tag union, list, `Dict`, `Set` or
## number has one with no code, and a type with no encoding is a compile error. An app picks
## its codec once and every key uses it:
##
## ```roc
## codec = |{}| Codec.msgpack({})
##
## theme : Codec([Light, Dark])
## theme = codec({})
## ```
##
## `encode` can fail with a reason (`Unencodable`: a `NaN` in JSON, a nested record in a
## form), `decode` with a reason (`Invalid`: the bytes are not a value of the type).
## `media_type` is what an HTTP body sends as `Content-Type` and asks for as `Accept`;
## `text` says the bytes are UTF-8 text, so a string store keeps them as text and not as
## base64. An unused half is dropped by the compiler: an app that only decodes pays for
## the decoder alone.
Codec(a) := {
	encode : a -> Try(List(U8), [Unencodable(Str)]),
	decode : List(U8) -> Try(a, [Invalid(Str)]),
	media_type : Str,
	text : Bool,
}.{

	## The type as JSON text (`application/json`). `Unencodable(reason)` carries the
	## builtin's reason for a value JSON cannot hold (`NaN`, an infinity). A number above
	## 2^53 is exact here, but another reader of the text may lose it: use `Codec.msgpack` for
	## storage.
	json : {} -> Codec(a) where [a.Json.Encodable(err), a.Json.Parseable([InvalidJson(Str)])]
	json = |{}| Codec.{
		encode: |v| Json.to_str_try(v).map_ok(Str.to_utf8).map_err(|e| Unencodable(Str.inspect(e))),
		decode: |raw| {
			src = Str.from_utf8(raw) ? |_| Invalid("not UTF-8")
			Json.parse(src).map_err(|InvalidJson(m)| Invalid(m))
		},
		media_type: "application/json",
		text: Bool.True,
	}

	## The type as MessagePack (`application/msgpack`, the package roc-msgpack): plain MessagePack
	## bytes that any MessagePack reader can read, smaller than JSON text for typical values, exact
	## for every number, never `Unencodable`. A stored value has no version byte: version it by
	## its key name or `or_older`. Bytes that boink 0.0.7 stored for a record with an absent
	## field (a header that counts the absent fields too) are also read, unless a list or dict in
	## them has more than 65,536 entries. `decode` limits the memory that bad bytes can reserve
	## (`MsgPackLimit`).
	msgpack : {} -> Codec(a) where [a.MsgPack.Encodable([]), a.MsgPack.Parseable(MsgPack.Err)]
	msgpack = |{}| Codec.{
		encode: |v| Ok(MsgPack.encode(v)),
		decode: |raw|
			# 0.0.7 wrote the declared field count as a record's map header.
			MsgPackLimit.decode(raw, |doc| MsgPack.parse_declared_count(doc)).map_err(
				|e|
					match e {
						InvalidMsgPack(at) => Invalid("msgpack: invalid at byte ${at.to_str()}")
						MissingField => Invalid("msgpack: missing field")
					},
			),
		media_type: "application/msgpack",
		text: Bool.False,
	}

	## A flat record, or a `Dict` of `Str` to `Str` or `List(Str)`, as an HTML form body or a
	## URL's query (`application/x-www-form-urlencoded`, see `FormUrl`): a field is a `key=value`
	## pair, a `List` field repeats its key, a `Try(_, [Missing])` or `?:` field is absent when
	## missing. A nested record, a tuple or a tag with a payload is `Unencodable("form: nested")`.
	## `decode` reads `+` and `%20` as a space and skips keys the record lacks.
	form : {} -> Codec(a) where [a.FormUrl.Encodable(FormUrl.EncodeErr), a.FormUrl.Parseable(FormUrl.Err)]
	form = |{}| Codec.{
		encode: |v| FormUrl.encode(v),
		decode: |raw|
			FormUrl.parse(raw).map_err(|InvalidForm(why)| Invalid(why)),
		media_type: "application/x-www-form-urlencoded",
		text: Bool.True,
	}

	## A `Str` as its UTF-8 bytes, no quotes (`text/plain; charset=utf-8`): the codec of a
	## plain string value.
	text : Codec(Str)
	text = Codec.{
		encode: |s| Ok(s.to_utf8()),
		decode: |raw| Str.from_utf8(raw).map_err(|_| Invalid("not UTF-8")),
		media_type: "text/plain; charset=utf-8",
		text: Bool.True,
	}

	## Raw bytes with the given media type (`"image/png"`): no change in either direction.
	bytes : Str -> Codec(List(U8))
	bytes = |media_type| Codec.{
		encode: |b| Ok(b),
		decode: |b| Ok(b),
		media_type,
		text: Bool.False,
	}

	## Read with `codec`; when that fails, read `older` and upgrade its value. Writing uses
	## `codec`, so the next store replaces an old form with the new one. When neither reads,
	## the error is `codec`'s (the current form's reason, not the oldest one's). Chain it for
	## more than one past form: `codec.or_older(v2, up2).or_older(v1, up1)`.
	or_older : Codec(a), Codec(b), (b -> a) -> Codec(a)
	or_older = |codec, older, upgrade| {
		new = codec.decode
		Codec.{
			encode: codec.encode,
			decode: |raw|
				match new(raw) {
					Ok(v) => Ok(v)
					Err(e) => (older.decode)(raw).map_ok(upgrade).map_err(|_| e)
				},
			media_type: codec.media_type,
			text: codec.text,
		}
	}

	## The codec of a type made from `a`: a newtype or a change of unit. `to` converts a
	## value on the way out, `from` on the way in.
	map : Codec(a), (a -> b), (b -> a) -> Codec(b)
	map = |codec, from, to| Codec.{
		encode: |v| (codec.encode)(to(v)),
		decode: |raw| (codec.decode)(raw).map_ok(from),
		media_type: codec.media_type,
		text: codec.text,
	}

	## The bytes of `value`, or why it has none.
	encode : Codec(a), a -> Try(List(U8), [Unencodable(Str)])
	encode = |c, v| (c.encode)(v)

	## The value in `bytes`, or why they are not one.
	decode : Codec(a), List(U8) -> Try(a, [Invalid(Str)])
	decode = |c, raw| (c.decode)(raw)
}

# A long list with a bad entry is refused at its header (`MsgPackLimit`), at byte 0 and not at the
# entry.
expect {
	numbers : Codec(List(U8))
	numbers = Codec.msgpack({})
	numbers.decode([0xdd, 0, 1, 0, 1].concat(List.repeat(0xc0, 65537))) == Err(Invalid("msgpack: invalid at byte 0"))
}
