import core.Codec
import core.FormUrl

## `FormUrl` and `Codec.form` (packages/core/FormUrl.roc): the pairs of a record or a `Dict`, the
## percent forms, repeated keys, missing keys, and what is refused.
FormUrlTests :: [].{}

Search : { q : Str, page : U32, tags : List(Str), exact : Bool }

search : Search
search = { q: "a b&c=d", page: 2, tags: ["x", "y z"], exact: Bool.True }

text : List(U8) -> Str
text = |bytes| Str.from_utf8_lossy(bytes)

read : Str -> Try(Search, FormUrl.Err)
read = |s| FormUrl.parse(s.to_utf8())

# ------------------------------------------------------------------ writing

# One pair per field in the record's order, a list field repeats its key, `+` for a space and
# `%XX` for the rest.
expect FormUrl.encode(search).map_ok(text) == Ok("exact=true&page=2&q=a+b%26c%3Dd&tags=x&tags=y+z")

expect {
	v : { s : Str }
	v = { s: "é *-._~/" }
	FormUrl.encode(v).map_ok(text) == Ok("s=%C3%A9+*-._%7E%2F")
}

# An empty list writes nothing, an empty record the empty form.
expect {
	v : { a : U8, tags : List(Str) }
	v = { a: 1, tags: [] }
	FormUrl.encode(v).map_ok(text) == Ok("a=1")
}

expect {
	v : {}
	v = {}
	FormUrl.encode(v) == Ok([])
}

# Numbers, `Bool`, a tag with no payload.
Mode : [Light, Dark]

expect {
	v : { n : I64, d : Dec, f : F64, b : Bool, m : Mode }
	v = { n: -5, d: 1.5, f: 2.5, b: Bool.False, m: Dark }
	FormUrl.encode(v).map_ok(text) == Ok("b=false&d=1.5&f=2.5&m=Dark&n=-5")
}

# ------------------------------------------------------------------ reading

expect read("q=a+b%26c%3Dd&page=2&tags=x&tags=y+z&exact=true") == Ok(search)

# `%20` and `+` are both a space; the order of keys does not matter.
expect read("exact=true&tags=x&tags=y%20z&page=2&q=a%20b%26c%3Dd") == Ok(search)

expect {
	r : Try(Search, FormUrl.Err)
	r = FormUrl.parse(FormUrl.encode(search) ?? [])
	r == Ok(search)
}

# A repeated key collects every value in order, also when the pairs are not next to each other.
expect {
	r : Try({ tags : List(Str), q : Str }, FormUrl.Err)
	r = FormUrl.parse("tags=1&q=z&tags=2&tags=3".to_utf8())
	r == Ok({ tags: ["1", "2", "3"], q: "z" })
}

# A scalar field with a repeated key takes the last value.
expect {
	r : Try({ q : Str }, FormUrl.Err)
	r = FormUrl.parse("q=1&q=2&q=3".to_utf8())
	r == Ok({ q: "3" })
}

# A key the record lacks is skipped, an empty segment too; a pair with no `=` is the empty value.
expect {
	r : Try({ q : Str, flag : Str }, FormUrl.Err)
	r = FormUrl.parse("z=9&&q=1&flag&utm=a%20b".to_utf8())
	r == Ok({ q: "1", flag: "" })
}

# A missing key: an error for a required field, absent for an optional one.
expect {
	r : Try({ q : Str, page : U32 }, FormUrl.Err)
	r = FormUrl.parse("q=1".to_utf8())
	r == Err(InvalidForm("form: missing field page"))
}

expect {
	r : Try({ q : Str, page : Try(U32, [Missing]) }, FormUrl.Err)
	r = FormUrl.parse("q=1".to_utf8())
	r == Ok({ q: "1", page: Err(Missing) })
}

expect {
	r : Try({ q : Str, page : Try(U32, [Missing]) }, FormUrl.Err)
	r = FormUrl.parse("q=1&page=4".to_utf8())
	r == Ok({ q: "1", page: Ok(4) })
}

expect {
	v : { q : Str, page : Try(U32, [Missing]) }
	v = { q: "1", page: Err(Missing) }
	FormUrl.encode(v).map_ok(text) == Ok("q=1")
}

expect {
	r : Try({ page : I32, n : Dec, f : F32, m : Mode }, FormUrl.Err)
	r = FormUrl.parse("page=-4&n=0.25&f=1.5&m=Light".to_utf8())
	r == Ok({ page: -4, n: 0.25, f: 1.5, m: Light })
}

# Dict at the top: the keys are the dict's.
expect {
	r : Try(Dict(Str, Str), FormUrl.Err)
	r = FormUrl.parse("b=2&a=1&c=%C3%A9".to_utf8())
	match r {
		Ok(d) => d.to_list() == [("b", "2"), ("a", "1"), ("c", "é")]
		Err(_) => Bool.False
	}
}

expect {
	r : Try(Dict(Str, List(Str)), FormUrl.Err)
	r = FormUrl.parse("t=1&u=2&t=3".to_utf8())
	match r {
		Ok(d) => d.to_list() == [("t", ["1", "3"]), ("u", ["2"])]
		Err(_) => Bool.False
	}
}

expect {
	d : Dict(Str, List(Str))
	d = Dict.from_list([("t", ["1", "3"]), ("u", ["2"])])
	FormUrl.encode(d).map_ok(text) == Ok("t=1&t=3&u=2")
}

expect {
	d : Dict(Str, Str)
	d = Dict.from_list([("k y", "v&w")])
	r : Try(Dict(Str, Str), FormUrl.Err)
	r = FormUrl.parse(FormUrl.encode(d) ?? [])
	FormUrl.encode(d).map_ok(text) == Ok("k+y=v%26w") and r.map_ok(|back| back.to_list()) == Ok([("k y", "v&w")])
}

# The empty form: no pairs.
expect {
	r : Try(Dict(Str, Str), FormUrl.Err)
	r = FormUrl.parse([])
	r.map_ok(|d| d.len()) == Ok(0)
}

# ------------------------------------------------------------------ refused

# Writing: a nested record, a tuple, a tag with a payload, a list of lists, a top-level scalar,
# a NaN.
expect {
	v : { a : { b : U8 } }
	v = { a: { b: 1 } }
	FormUrl.encode(v) == Err(Unencodable("form: nested"))
}

expect {
	v : { a : (U8, U8) }
	v = { a: (1, 2) }
	FormUrl.encode(v) == Err(Unencodable("form: nested"))
}

expect {
	v : { a : [Run(U8), Idle] }
	v = { a: Run(1) }
	FormUrl.encode(v) == Err(Unencodable("form: nested"))
}

expect {
	v : { a : List(List(U8)) }
	v = { a: [[1]] }
	FormUrl.encode(v) == Err(Unencodable("form: nested"))
}

expect {
	v : { a : List({ b : U8 }) }
	v = { a: [{ b: 1 }] }
	FormUrl.encode(v) == Err(Unencodable("form: nested"))
}

expect FormUrl.encode("x") == Err(Unencodable("form: not a record or Dict"))

expect FormUrl.encode(1.U8) == Err(Unencodable("form: not a record or Dict"))

expect {
	v : { f : F64 }
	v = { f: F64.nan }
	FormUrl.encode(v) == Err(Unencodable("form: NaN or infinity"))
}

# Reading: the same shapes, a bad escape, bytes that are not UTF-8, a value of the wrong type.
expect {
	r : Try({ a : { b : U8 } }, FormUrl.Err)
	r = FormUrl.parse("a=1".to_utf8())
	r == Err(InvalidForm("form: nested"))
}

expect {
	r : Try(Str, FormUrl.Err)
	r = FormUrl.parse("a=1".to_utf8())
	r == Err(InvalidForm("form: not a record or Dict"))
}

expect {
	r : Try({ a : Str }, FormUrl.Err)
	r = FormUrl.parse("a=%G1".to_utf8())
	r == Err(InvalidForm("form: bad percent escape"))
}

expect {
	r : Try({ a : Str }, FormUrl.Err)
	r = FormUrl.parse("a=%4".to_utf8())
	r == Err(InvalidForm("form: bad percent escape"))
}

expect {
	r : Try({ a : Str }, FormUrl.Err)
	r = FormUrl.parse("a=%FF".to_utf8())
	r == Err(InvalidForm("form: not UTF-8"))
}

expect {
	r : Try({ a : U8 }, FormUrl.Err)
	r = FormUrl.parse("a=300".to_utf8())
	r == Err(InvalidForm("form: a: not a number"))
}

expect {
	r : Try({ a : Bool }, FormUrl.Err)
	r = FormUrl.parse("a=yes".to_utf8())
	r == Err(InvalidForm("form: a: not true or false"))
}

expect {
	r : Try({ m : Mode }, FormUrl.Err)
	r = FormUrl.parse("m=Blue".to_utf8())
	r.is_err()
}

# ------------------------------------------------------------------ Codec.form

expect {
	c : Codec(Search)
	c = Codec.form({})
	c.media_type == "application/x-www-form-urlencoded" and c.text and c.decode(c.encode(search) ?? []) == Ok(search)
}

expect {
	c : Codec(Search)
	c = Codec.form({})
	c.decode("q=1".to_utf8()) == Err(Invalid("form: missing field exact")) and c.decode([0xFF]).is_err()
}

expect {
	c : Codec({ a : { b : U8 } })
	c = Codec.form({})
	c.encode({ a: { b: 1 } }) == Err(Unencodable("form: nested"))
}
