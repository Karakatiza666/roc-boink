import Bin

## `Codec(a)`: how a value of type `a` becomes bytes and comes back, as one value that
## storage (`Stored`), HTTP bodies and replies (fetch) and forms take. The format is chosen
## where the `Codec` is made, once for an app: `Codec.json({})` (readable, the format of
## HTTP APIs), `Codec.bin({})` (compact, exact for `I64`, `U64` and `Dec`), `Codec.text`
## (a `Str` as it is), `Codec.bytes(media_type)` (raw bytes), `Codec.form({})` (a flat record
## as `application/x-www-form-urlencoded`).
##
## A codec is derived from the type: a record, tuple, tag union, list, `Dict`, `Set` or
## number has one with no code, and a type with no encoding is a compile error. An app picks
## its codec once and every key uses it:
##
## ```roc
## codec = |{}| Codec.bin({})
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
	## 2^53 is exact here, but another reader of the text may lose it: use `Codec.bin` for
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

	## The type in `Bin` (`application/x-boink-bin`, see `Bin`): a third of the size of JSON
	## in a 4-field record, exact for every number, never `Unencodable`.
	bin : {} -> Codec(a) where [a.Bin.Encodable([]), a.Bin.Parseable(Bin.Err)]
	bin = |{}| Codec.{
		encode: |v| Ok(Bin.encode(v)),
		decode: |raw|
			Bin.parse(raw).map_err(
				|e|
					match e {
						InvalidBin(at) => Invalid("bin: invalid at byte ${at.to_str()}")
						MissingField(name) => Invalid("bin: missing field ${name}")
					},
			),
		media_type: "application/x-boink-bin",
		text: Bool.False,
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
