## The result of checking one value: the output or every issue, and a hint for each field the
## check looked at. A record of `Checked` fields combines with the record builder
## (`{ name: ..., age: ... }.Checked`): the issues and the hints of all fields are kept.
Checked(a, e) := { out : Try(a, List(Checked.Issue(e))), hints : List(Checked.Hint) }.{

	## Why a value is not valid. `Custom(e)` carries the app's own reasons, `Server(text)` a
	## message a server sent for the field. A view turns a code into text (`en`).
	Code(e) : [
		Required,
		TooShort(U64),
		TooLong(U64),
		TooFew(U64),
		TooMany(U64),
		NotEmail,
		NotUrl,
		Malformed,
		NotStep(Str),
		Below(Str),
		Above(Str),
		NotOneOf(List(Str)),
		Server(Str),
		Custom(e),
	]

	## One problem at a path (`rows.k7.label`, `""` for the checked value itself).
	Issue(e) : { path : Str, code : Checked.Code(e) }

	## What a field's rules say, for the native attributes of its input. `0` and `""` mean
	## none. `index` is `path` with each row key replaced by the row's index (`rows.1.label`),
	## which is how a server's index paths are mapped back to keys.
	Hint : { path : Str, index : Str, required : Bool, min_len : U64, max_len : U64, min : Str, max : Str, step : Str }

	## The whole outcome of a check: the output or the issues, and the hints. The same shape
	## as core's `Form.Report`.
	Report(o, e) : { output : Try(o, List(Checked.Issue(e))), hints : List(Checked.Hint) }

	## What a text-entry input holds when its text may not be a value of the type yet: `Empty`
	## for `""`, `Bad(text)` for text that is not one. The same shape as core's `Bind.Entry`.
	Entry(t) : Try(t, [Empty, Bad(Str)])

	## A rule, the one shape of `Text`, `Num` and `Value`: `test` checks (or changes) the value,
	## `note` records the rule in the field's hint.
	Rule(a, e) : { test : a -> Try(a, Checked.Code(e)), note : Checked.Hint -> Checked.Hint }

	pass : a -> Checked(a, e)
	pass = |a| { out: Ok(a), hints: [] }

	fail : Str, Checked.Code(e) -> Checked(a, e)
	fail = |path, code| { out: Err([{ path, code }]), hints: [] }

	## A hint with every field empty: the base to write a rule's hint with.
	blank : {} -> Checked.Hint
	blank = |{}| { path: "", index: "", required: Bool.False, min_len: 0, max_len: 0, min: "", max: "", step: "" }

	map : Checked(a, e), (a -> b) -> Checked(b, e)
	map = |c, f| { out: c.out.map_ok(f), hints: c.hints }

	## Apply a rule to the result: it runs when the value is still good, and its note goes into
	## every hint.
	apply : Checked(a, e), Checked.Rule(a, e) -> Checked(a, e)
	apply = |c, r| {
		out =
			match c.out {
				Ok(a) => (r.test)(a).map_err(|code| [{ path: "", code }])
				Err(is) => Err(is)
			}
		{ out, hints: c.hints.map(r.note) }
	}

	## The record builder's combinator: both passed, or the issues of both. Hints join.
	map2 : Checked(a, e), Checked(b, e), (a, b -> c) -> Checked(c, e)
	map2 = |ca, cb, f| {
		out =
			match (ca.out, cb.out) {
				(Ok(a), Ok(b)) => Ok(f(a, b))
				(Err(x), Err(y)) => Err(x.concat(y))
				(Err(x), _) => Err(x)
				(_, Err(y)) => Err(y)
			}
		{ out, hints: ca.hints.concat(cb.hints) }
	}

	## Put `key` in front of every path (`city` becomes `address.city`).
	under : Checked(a, e), Str -> Checked(a, e)
	under = |c, key| c.under_row(key, key)

	## `under` for a keyed row: paths take the row's `key`, indexes take its position.
	under_row : Checked(a, e), Str, Str -> Checked(a, e)
	under_row = |c, key, index| {
		out = c.out.map_err(|is| is.map(|i| { ..i, path: join(key, i.path) }))
		hints = c.hints.map(|h| { ..h, path: join(key, h.path), index: join(index, h.index) })
		{ out, hints }
	}

	to_try : Checked(a, e) -> Try(a, List(Checked.Issue(e)))
	to_try = |c| c.out

	## The output (or the issues) with the hints.
	report : Checked(a, e) -> Checked.Report(a, e)
	report = |c| { output: c.out, hints: c.hints }

	## The body of a 422 response that `Form` reads: `{"errors":[{"path":"email","message":"..."}]}`,
	## one entry per issue, `text` giving the message of a code (`|c| Checked.en(c, custom)`).
	problem : List(Checked.Issue(e)), (Checked.Code(e) -> Str) -> Str
	problem = |issues, text| {
		entry = |i| "{\"path\":${quote(i.path)},\"message\":${quote(text(i.code))}}"
		"{\"errors\":[${Str.join_with(issues.map(entry), ",")}]}"
	}

	## English text of a code; `custom` gives the app's own (`|Taken| "That name is taken"`).
	en : Checked.Code(e), (e -> Str) -> Str
	en = |code, custom|
		match code {
			Required => "Required"
			TooShort(n) => "At least ${n.to_str()} characters"
			TooLong(n) => "At most ${n.to_str()} characters"
			TooFew(n) => "At least ${n.to_str()} items"
			TooMany(n) => "At most ${n.to_str()} items"
			NotEmail => "Not an email address"
			NotUrl => "Not a URL"
			Malformed => "Not a valid value"
			NotStep(s) => "Not a multiple of ${s}"
			Below(x) => "At least ${x}"
			Above(x) => "At most ${x}"
			NotOneOf(_) => "Not one of the choices"
			Server(msg) => msg
			Custom(e) => custom(e)
		}
}

join : Str, Str -> Str
join = |key, path| if (path == "") key else "${key}.${path}"

# A JSON string: quotes, backslashes, newlines, returns and tabs are escaped.
quote : Str -> Str
quote = |t| "\"${t.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t")}\""
