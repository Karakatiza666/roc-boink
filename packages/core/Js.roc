import Bind

## The values that cross between a template and a custom element (`<sl-input value={name}>`,
## docs/TEMPLATES_DESIGN.md "Values of custom elements"). boink writes the calls. A value goes to the element as
## JSON, or as `'` and a text: an app whose values are text, `Bool` and numbers links no JSON.
Js :: [].{

	## A text.
	text : Str -> Str
	text = |t| "'${t}"

	flag : Bool -> Str
	flag = |b| if (b) "true" else "false"

	## The text of a field that is a `Bind.Entry(t)`.
	entry : Bind.Entry(t) -> Str where [t.to_str : t -> Str]
	entry = |e| Js.text(Bind.entry_text(e))

	## Any value that JSON can hold; "" for one that it cannot, such as `NaN`: the runtime then
	## reports it and leaves the element as it is.
	json : a -> Str where [a.Json.Encodable(err)]
	json = |v| Json.to_str_try(v) ?? ""

	## A value of an element, of the type that the template uses.
	read : Str -> Try(a, [InvalidJson(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	read = |json_text| Json.parse(json_text)

	## The value that `send({ picked: v })` of a `.js` component gives for `name`. `wire` is a line `name JSON`
	## for each value.
	sent : Str, Str -> Try(a, [InvalidJson(Str), NotSent]) where [a.Json.Parseable([InvalidJson(Str)])]
	sent = |wire, name|
		match wire.split_on("\n").find_first(|l| l.starts_with("${name} ")) {
			Ok(l) =>
				match Json.parse(l.drop_prefix("${name} ")) {
					Ok(v) => Ok(v)
					Err(InvalidJson(why)) => Err(InvalidJson(why))
				}
			Err(_) => Err(NotSent)
		}

	read_flag : Str -> Try(Bool, [InvalidJson(Str)])
	read_flag = |json_text|
		match json_text {
			"true" => Ok(Bool.True)
			"false" => Ok(Bool.False)
			_ => Err(InvalidJson("${json_text} is no Bool"))
		}

	## A field for text has a number as a string.
	read_number : Str -> Try(n, [InvalidJson(Str)]) where [n.from_str : Str -> Try(n, _e)]
	read_number = |json_text| {
		N : n
		N.from_str(json_text.drop_prefix("\"").drop_suffix("\"")).map_err(|_| InvalidJson("${json_text} is no number of the field's type"))
	}

	## The attribute that the static render of a page has for the value: a text or a number as it is,
	## `True` as an attribute without a value. A list or a record has none.
	attribute : Str -> [Value(Str), Present, Absent]
	attribute = |wire|
		match wire.to_utf8() {
			['\'', .. as rest] => Value(Str.from_utf8_lossy(rest))
			['"', ..] => Value(Json.parse(wire) ?? "")
			[c, ..] if (c == '-' or (c >= '0' and c <= '9')) => Value(wire)
			_ => if (wire == "true") Present else Absent
		}
}

expect Js.attribute(Js.text("a\"b")) == Value("a\"b")
expect Js.attribute(Js.json("a\"b\n")) == Value("a\"b\n")
expect Js.attribute(Js.json(-3.I64)) == Value("-3") and Js.attribute((2.5.Dec).to_str()) == Value("2.5")
expect Js.attribute(Js.flag(Bool.True)) == Present and Js.attribute(Js.json(Bool.False)) == Absent
expect Js.attribute(Js.json([1.U8])) == Absent and Js.attribute(Js.json({ a: 1.U8 })) == Absent and Js.attribute("") == Absent
expect Js.json(F64.from_str("NaN") ?? 0) == ""
expect Js.read_number("3.5") == Ok(3.5.F64)
expect Js.read_number("\"12\"") == Ok(12.U8)
expect {
	n : Try(U8, [InvalidJson(Str)])
	n = Js.read_number("\"\"")
	n.is_err()
}
expect {
	n : Try(U8, [InvalidJson(Str)])
	n = Js.read_number("300")
	n.is_err()
}
expect Js.read("[{\"name\":\"a\",\"extra\":1}]") == Ok([{ name: "a" }])
expect Js.sent("zoom 2\npicked {\"Point\":3}", "picked") == Ok(Point(3.U64))
expect Js.sent("zoom 2\npicked 3", "zoom") == Ok(2.U8)
expect {
	n : Try(U8, [InvalidJson(Str), NotSent])
	n = Js.sent("zoom 2.5", "zoom")
	n != Err(NotSent) and n.is_err()
}
expect {
	n : Try(U8, [InvalidJson(Str), NotSent])
	n = Js.sent("zoomed 2", "zoom")
	n == Err(NotSent)
}
