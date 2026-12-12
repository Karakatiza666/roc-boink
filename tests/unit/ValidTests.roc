## The validation package `valid` (packages/valid): every rule, the record builder and its
## paths, keyed and plain lists, hints, refine, the codes and `en`, Date and Time.
import valid.Checked
import valid.Date
import valid.Num
import valid.Schema
import valid.Text
import valid.Time
import valid.Value

ValidTests :: [].{}

Row : { id : Str, label : Str }

Plan : [Free, Pro, Team]

Draft : { name : Str, age : Checked.Entry(U8), email : Str, nick : Str, agree : Bool, plan : Try(Plan, [None]), start : Checked.Entry(Date), rows : List(Row) }

User : { name : Str, age : U8, email : Str, nick : Try(Str, [Missing]), agree : Bool, plan : Plan, start : Date, rows : List(Str) }

row : Schema(Row, Str, [Taken])
row = Schema.object(|r| Text.new({}).trim().required().at("label", r.label))

user : Schema(Draft, User, [Taken])
user = Schema.object(
	|d| {
		name: Text.new({}).trim().min_len(2).at("name", d.name),
		age: Num.new({}).min(13).max(130).at("age", d.age),
		email: Text.new({}).trim().email().at("email", d.email),
		nick: Text.new({}).trim().max_len(20).optional().at("nick", d.nick),
		agree: Value.new({}).accepted().at("agree", d.agree),
		plan: Value.new({}).required().at("plan", d.plan),
		start: Num.new({}).at("start", d.start),
		rows: row.list(|r, _| r.id).min_items(1).at("rows", d.rows),
	}.Checked,
)

# The code of the one issue a single rule gives (the field's own, at path "").
only : Try(a, List(Checked.Issue(e))) -> Try(a, Checked.Code(e))
only = |r|
	match r {
		Ok(a) => Ok(a)
		Err(is) => Err(is.first().map_ok(|i| i.code) ?? Required)
	}

jan1 : Date
jan1 = Date.from_str("2025-01-01") ?? { year: 0, month: 1, day: 1 }

good : Draft
good = { name: " Ann ", age: Ok(30), email: "a@b.c", nick: "", agree: Bool.True, plan: Ok(Pro), start: Ok(jan1), rows: [{ id: "k7", label: "x" }] }

bad : Draft
bad = { name: "A", age: Ok(7), email: "ab.c", nick: "", agree: Bool.False, plan: Err(None), start: Err(Bad("2023-02-29")), rows: [{ id: "k7", label: " " }, { id: "k9", label: "ok" }] }

paths : Try(a, List(Checked.Issue(e))) -> List(Str)
paths = |r|
	match r {
		Ok(_) => []
		Err(is) => is.map(|i| i.path)
	}

code_at : Try(a, List(Checked.Issue(e))), Str -> Try(Checked.Code(e), [None])
code_at = |r, path|
	match r {
		Ok(_) => Err(None)
		Err(is) =>
			match is.find_first(|i| i.path == path) {
				Ok(i) => Ok(i.code)
				Err(_) => Err(None)
			}
	}

expect user.parse(good) == Ok({ name: "Ann", age: 30, email: "a@b.c", nick: Err(Missing), agree: Bool.True, plan: Pro, start: jan1, rows: ["x"] })

# Every field's issue, in field order, with the row's key in its path.
expect paths(user.parse(bad)) == ["name", "age", "email", "agree", "plan", "start", "rows.k7.label"]

# The code of each issue (the rule that failed).
expect {
	r = user.parse(bad)
	code_at(r, "name") == Ok(TooShort(2)) and code_at(r, "age") == Ok(Below("13")) and code_at(r, "email") == Ok(NotEmail) and code_at(r, "agree") == Ok(Required) and code_at(r, "plan") == Ok(Required) and code_at(r, "start") == Ok(Malformed) and code_at(r, "rows.k7.label") == Ok(Required)
}

# A row key names the row, not its place: the same row moved keeps its path, the index hint follows the place.
expect {
	moved = { ..bad, rows: [{ id: "k9", label: "ok" }, { id: "k7", label: " " }] }
	paths(user.parse(moved)) == ["name", "age", "email", "agree", "plan", "start", "rows.k7.label"] and user.report(moved).hints.any(|h| h.path == "rows.k7.label" and h.index == "rows.1.label")
}

# min_items: TooFew at the list, with the rows' own issues after it.
expect {
	r = user.parse({ ..good, rows: [] })
	paths(r) == ["rows"] and code_at(r, "rows") == Ok(TooFew(1))
}
expect {
	short : Schema(List(Row), List(Str), [Taken])
	short = row.list(|r, _| r.id).min_items(2)
	paths(short.parse([{ id: "a", label: " " }])) == ["", "a.label"]
}

# Hints: every `at` records them, on a pass and on a failure.
expect {
	h = user.report(good).hints
	one = |p| h.find_first(|x| x.path == p)
	name = one("name")
	age = one("age")
	nick = one("nick")
	rows = one("rows")
	row_label = one("rows.k7.label")
	name == Ok({ path: "name", index: "name", required: Bool.True, min_len: 2, max_len: 0, min: "", max: "", step: "" }) and age == Ok({ path: "age", index: "age", required: Bool.True, min_len: 0, max_len: 0, min: "13", max: "130", step: "" }) and nick == Ok({ path: "nick", index: "nick", required: Bool.False, min_len: 0, max_len: 20, min: "", max: "", step: "" }) and rows == Ok({ path: "rows", index: "rows", required: Bool.True, min_len: 1, max_len: 0, min: "", max: "", step: "" }) and row_label == Ok({ path: "rows.k7.label", index: "rows.0.label", required: Bool.True, min_len: 0, max_len: 0, min: "", max: "", step: "" })
}
expect user.report(bad).hints.len() == 10 and user.report(good).hints.len() == 9

# A plain list: index paths; a checkbox group.
expect {
	tags : Schema(List(Str), List(Str), [Taken])
	tags = Text.new({}).trim().min_len(2).list(|_, n| n.to_str())
	r = tags.report(["ab", "c"])
	paths(r.output) == ["1"] and r.hints.map(|h| h.path) == ["0", "1"] and r.hints.map(|h| h.index) == ["0", "1"]
}

# Text rules: order, trim, lower, one_of, max_len, custom check, length in characters.
expect Text.new({}).trim().lower().at("x", "  AbC ").to_try() == Ok("abc")
expect only(Text.new({}).min_len(2).parse("")) == Err(Required)
expect only(Text.new({}).min_len(2).parse("é")) == Err(TooShort(2))
expect only(Text.new({}).min_len(2).parse("éé")) == Ok("éé")
expect only(Text.new({}).max_len(2).parse("abc")) == Err(TooLong(2))
expect only(Text.new({}).required().parse("")) == Err(Required)
expect only(Text.new({}).trim().required().parse("  ")) == Err(Required)
expect only(Text.new({}).one_of(["a", "b"]).parse("c")) == Err(NotOneOf(["a", "b"]))
expect only(Text.new({}).email().parse("a b@c.d")) == Err(NotEmail)
expect only(Text.new({}).email().parse("a@b..c")) == Err(NotEmail)
expect only(Text.new({}).email().parse("a@b.c")) == Ok("a@b.c")
expect {
	t : Text([NoSpace])
	t = Text.new({}).check(|s| !s.contains(" "), NoSpace)
	only(t.parse("a b")) == Err(Custom(NoSpace))
}
# The first failing step wins; an earlier trim makes a later length rule see the trimmed text.
expect only(Text.new({}).trim().min_len(3).max_len(2).parse(" ab ")) == Err(TooShort(3))

# optional(): empty is Missing, anything else goes through the rules; never required.
expect {
	s = Text.new({}).trim().min_len(3).optional()
	s.parse("  ") == Ok(Err(Missing)) and s.parse("abcd") == Ok(Ok("abcd")) and paths(s.parse("ab")) == [""] and s.report("").hints.all(|h| !h.required)
}
expect {
	s = Num.new({}).min(1.U8).optional()
	e : Checked.Entry(U8)
	e = Err(Empty)
	s.parse(e) == Ok(Err(Missing)) and s.parse(Ok(5)) == Ok(Ok(5)) and s.parse(Err(Bad("x"))) == Err([{ path: "", code: Malformed }]) and s.report(e).hints.all(|h| !h.required)
}

# Num: Empty is Required, Bad is Malformed, bounds are inclusive, over any ordered type.
expect {
	n = Num.new({}).min(13.U8).max(130)
	e : Checked.Entry(U8)
	e = Err(Empty)
	only(n.parse(e)) == Err(Required) and only(n.parse(Err(Bad("1.")))) == Err(Malformed) and only(n.parse(Ok(12))) == Err(Below("13")) and only(n.parse(Ok(13))) == Ok(13) and only(n.parse(Ok(130))) == Ok(130) and only(n.parse(Ok(131))) == Err(Above("130"))
}
expect only(Num.new({}).min(-5.I64).parse(Ok(-6))) == Err(Below("-5"))
expect only(Num.new({}).max(2.5.Dec).parse(Ok(3.0.Dec))) == Err(Above("2.5"))
expect {
	n : Num(U8, [Odd])
	n = Num.new({}).check(|x| x % 2 == 1, Odd)
	only(n.parse(Ok(2))) == Err(Custom(Odd)) and only(n.parse(Ok(3))) == Ok(3)
}
expect {
	lo = Date.from_str("2025-01-01") ?? jan1
	hi = Date.from_str("2025-12-31") ?? jan1
	n = Num.new({}).min(lo).max(hi)
	before = Date.from_str("2024-12-31") ?? jan1
	only(n.parse(Ok(before))) == Err(Below("2025-01-01")) and only(n.parse(Ok(lo))) == Ok(lo) and n.report(Ok(lo)).hints.first().map_ok(|h| (h.min, h.max)) == Ok(("2025-01-01", "2025-12-31"))
}
expect {
	lo = Time.from_str("09:00") ?? { hour: 0, minute: 0, second: 0 }
	early = Time.from_str("08:59:59") ?? lo
	only(Num.new({}).min(lo).parse(Ok(early))) == Err(Below("09:00"))
}

# Value: accepted, required, one_of, check.
expect only(Value.new({}).accepted().parse(Bool.False)) == Err(Required) and only(Value.new({}).accepted().parse(Bool.True)) == Ok(Bool.True)
expect {
	s = Value.new({}).required()
	p : Try(Plan, [None])
	p = Err(None)
	s.parse(p) == Err([{ path: "", code: Required }]) and s.parse(Ok(Team)) == Ok(Team) and s.report(p).hints.all(|h| h.required)
}
expect only(Value.new({}).one_of([1.U8, 2]).parse(3)) == Err(NotOneOf(["1", "2"])) and only(Value.new({}).one_of([1.U8, 2]).parse(2)) == Ok(2)
expect {
	v : Value(U8, [Even])
	v = Value.new({}).check(|n| n % 2 == 0, Even)
	only(v.parse(3)) == Err(Custom(Even)) and v.report(3).hints.all(|h| !h.required)
}

# Schema: map, try_map, refine (one issue, several, none; skipped when the schema failed).
Pair : { pass : Str, confirm : Str }

pair : Schema(Pair, Pair, [Mismatch])
pair = Schema.object(|p| { pass: Text.new({}).min_len(3).at("pass", p.pass), confirm: Text.new({}).at("confirm", p.confirm) }.Checked)

expect {
	same = pair.refine(|p| if (p.pass == p.confirm) [] else [{ path: "confirm", code: Custom(Mismatch) }])
	paths(same.parse({ pass: "abc", confirm: "abd" })) == ["confirm"] and same.parse({ pass: "abc", confirm: "abc" }) == Ok({ pass: "abc", confirm: "abc" }) and paths(same.parse({ pass: "a", confirm: "b" })) == ["pass"]
}
expect {
	two = pair.refine(|_| [{ path: "pass", code: Custom(Mismatch) }, { path: "confirm", code: Custom(Mismatch) }])
	paths(two.parse({ pass: "abc", confirm: "abc" })) == ["pass", "confirm"]
}
expect {
	s = Text.new({}).map(|t| t.count_utf8_bytes())
	s.parse("abc") == Ok(3)
}
expect {
	s : Schema(Str, U8, [Bad])
	s = Text.new({}).try_map(|t| U8.from_str(t).map_err(|_| Custom(Bad)))
	s.parse("7") == Ok(7) and s.parse("x") == Err([{ path: "", code: Custom(Bad) }]) and paths(s.parse("")) == [""]
}
# An object nests under its key: `address.city`.
expect {
	addr : Schema({ city : Str }, { city : Str }, [])
	addr = Schema.object(|a| Text.new({}).min_len(1).at("city", a.city).map(|city| { city: city }))
	outer : Schema({ address : { city : Str } }, { address : { city : Str } }, [])
	outer = Schema.object(|d| addr.at("address", d.address).map(|address| { address: address }))
	paths(outer.parse({ address: { city: "" } })) == ["address.city"] and outer.report({ address: { city: "" } }).hints.map(|h| h.path) == ["address.city"]
}

# `en`: every code has a text; Custom is the app's.
expect {
	en = |c| Checked.en(c, |Taken| "That name is taken")
	en(Required) == "Required" and en(TooShort(2)) == "At least 2 characters" and en(TooLong(5)) == "At most 5 characters" and en(TooFew(1)) == "At least 1 items" and en(TooMany(3)) == "At most 3 items" and en(NotEmail) == "Not an email address" and en(NotUrl) == "Not a URL" and en(Malformed) == "Not a valid value" and en(NotStep("5")) == "Not a multiple of 5" and en(Below("13")) == "At least 13" and en(Above("130")) == "At most 130" and en(NotOneOf([])) == "Not one of the choices" and en(Server("no")) == "no" and en(Custom(Taken)) == "That name is taken"
}

# The record builder keeps the issues of every field and joins the hints.
expect {
	c : Checked({ a : Str, b : Str }, [])
	c = { a: Checked.fail("a", Required), b: Checked.fail("b", Malformed) }.Checked
	c.to_try() == Err([{ path: "a", code: Required }, { path: "b", code: Malformed }])
}

# Date and Time: ISO text, days per month, leap years, order.
expect Date.from_str("2024-02-29").map_ok(|d| d.to_str()) == Ok("2024-02-29")
expect Date.from_str("2023-02-29") == Err(BadDate) and Date.from_str("1900-02-29") == Err(BadDate) and Date.from_str("2000-02-29").is_ok()
expect Date.from_str("2024-04-31") == Err(BadDate) and Date.from_str("2024-13-01") == Err(BadDate) and Date.from_str("24-01-01") == Err(BadDate) and Date.from_str("") == Err(BadDate)
expect {
	a = Date.from_str("2024-01-31") ?? jan1
	b = Date.from_str("2024-02-01") ?? jan1
	a < b and !(b < a) and !(a < a)
}
expect Time.from_str("09:05").map_ok(|t| t.to_str()) == Ok("09:05")
expect Time.from_str("09:05:07").map_ok(|t| t.to_str()) == Ok("09:05:07")
expect Time.from_str("24:00") == Err(BadTime) and Time.from_str("12:60") == Err(BadTime) and Time.from_str("9:05") == Err(BadTime) and Time.from_str("12") == Err(BadTime)
expect {
	a = Time.from_str("09:59") ?? { hour: 0, minute: 0, second: 0 }
	b = Time.from_str("10:00") ?? a
	a < b and !(b < a)
}

# `url`: an absolute URL with a host.
expect {
	u = Text.new({}).url()
	ok = ["https://example.com", "http://a.b/c?d=1#e", "ftp://h", "git+ssh://host:22/x"].all(|s| u.parse(s) == Ok(s))
	not_urls = ["", "example.com", "https://", "https:///x", "://x", "1http://x", "https://a b", "http:/x", "https://?q"].all(|s| only(u.parse(s)) == Err(NotUrl))
	ok and not_urls
}

# `step`: a multiple (integers, Dec), a zero step allows all, and the hint carries it.
expect {
	n = Num.new({}).step(5.U8)
	n.parse(Ok(0)) == Ok(0) and n.parse(Ok(15)) == Ok(15) and only(n.parse(Ok(7))) == Err(NotStep("5")) and n.report(Ok(5)).hints.map(|h| h.step) == ["5"]
}
expect {
	d = Num.new({}).step(0.25.Dec)
	d.parse(Ok(1.75.Dec)) == Ok(1.75.Dec) and only(d.parse(Ok(1.3.Dec))) == Err(NotStep("0.25")) and Num.new({}).step(0.U8).parse(Ok(7)) == Ok(7)
}
expect only(Num.new({}).step(3.I64).parse(Ok(-4))) == Err(NotStep("3")) and Num.new({}).step(3.I64).parse(Ok(-6)) == Ok(-6)

# `max_items`: `TooMany` before the rows' issues, the hint's `max_len`, and a list of exactly `n` passes.
expect {
	l = Text.new({}).min_len(1).list(|_, n| n.to_str()).max_items(2)
	l.parse(["a", "b"]) == Ok(["a", "b"]) and l.parse(["a", "b", ""]) == Err([{ path: "", code: TooMany(2) }, { path: "2", code: Required }]) and l.report(["a"]).hints.any(|h| h.max_len == 2 and h.path == "")
}

# `parse_with!` runs `more!` only on a passing parse (an effect, so an expect cannot call it: the
# decision after `more!` is `Schema.settle`, with its own expects in Schema.roc).
parse_with_check! : {} => Try(Str, List(Checked.Issue([Taken])))
parse_with_check! = |{}| Text.new({}).min_len(2).schema().parse_with!("bob", |_| [])

# `problem`: the 422 body of `Form`, with the text of each code escaped.
expect {
	text = |c| Checked.en(c, |Quoted| "say \"hi\"\\\n")
	Checked.problem([{ path: "email", code: Required }, { path: "rows.1.label", code: Custom(Quoted) }], text) == "{\"errors\":[{\"path\":\"email\",\"message\":\"Required\"},{\"path\":\"rows.1.label\",\"message\":\"say \\\"hi\\\"\\\\\\n\"}]}" and Checked.problem([], text) == "{\"errors\":[]}"
}
