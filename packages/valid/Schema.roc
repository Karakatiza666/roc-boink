import Checked

## How to check a value of type `i` and turn it into an `o`. The builders (`Text`, `Num`,
## `Value`) make the schema of one field, `object` joins fields into a record, and `list`
## checks the rows of a list. Closures live here and only here: the rules of a field are data.
Schema(i, o, e) := { run : i -> Checked(o, e) }.{

	## Check a value: its output, or every issue (`path` "" for the value itself).
	parse : Schema(i, o, e), i -> Try(o, List(Checked.Issue(e)))
	parse = |s, v| (s.run)(v).to_try()

	## `parse` with the hints of every field the check looked at.
	report : Schema(i, o, e), i -> Checked.Report(o, e)
	report = |s, v| (s.run)(v).report()

	## Check `v` as the field `key` of a record: paths and hints start with `key`.
	at : Schema(i, o, e), Str, i -> Checked(o, e)
	at = |s, key, v| (s.run)(v).under(key)

	## A record: `|d| { name: name.at("name", d.name), age: age.at("age", d.age) }.Checked`.
	object : (i -> Checked(o, e)) -> Schema(i, o, e)
	object = |f| { run: f }

	## Check every item of a list. `key_of(item, position)` names the item's path segment: a row
	## id for rows the user edits (`|r, _| r.id`, so an issue stays with its row when rows move),
	## `|_, n| n.to_str()` for a plain list. The hint's `index` always has the position.
	list : Schema(i, o, e), (i, U64 -> Str) -> Schema(List(i), List(o), e)
	list = |s, key_of| {
		run: |items| {
			start : (U64, Checked(List(o), e))
			start = (0, Checked.pass([]))
			(_, checked) =
				items.fold(
					start,
					|(n, acc), item| {
						row = (s.run)(item).under_row(key_of(item, n), n.to_str())
						(n + 1, Checked.map2(acc, row, |xs, x| xs.append(x)))
					},
				)
			checked
		},
	}

	## At least `n` items: `TooFew(n)` at the list, before the rows' own issues.
	min_items : Schema(List(i), List(o), e), U64 -> Schema(List(i), List(o), e)
	min_items = |s, n| {
		run: |items| {
			c = (s.run)(items)
			hint = { ..Checked.blank({}), required: n > 0, min_len: n }
			if items.len() < n {
				rows =
					match c.out {
						Err(is) => is
						Ok(_) => []
					}
				{ out: Err([{ path: "", code: TooFew(n) }].concat(rows)), hints: c.hints.append(hint) }
			} else {
				{ ..c, hints: c.hints.append(hint) }
			}
		},
	}

	## At most `n` items: `TooMany(n)` at the list, before the rows' own issues. The hint's
	## `max_len` is `n`.
	max_items : Schema(List(i), List(o), e), U64 -> Schema(List(i), List(o), e)
	max_items = |s, n| {
		run: |items| {
			c = (s.run)(items)
			hint = { ..Checked.blank({}), max_len: n }
			if items.len() > n {
				rows =
					match c.out {
						Err(is) => is
						Ok(_) => []
					}
				{ out: Err([{ path: "", code: TooMany(n) }].concat(rows)), hints: c.hints.append(hint) }
			} else {
				{ ..c, hints: c.hints.append(hint) }
			}
		},
	}

	## `parse`, then `more!` on the output when the schema passed: its issues (a name that is
	## taken, found by a database lookup) are the result. The closure carries its own context, so
	## the package names no effect type.
	parse_with! : Schema(i, o, e), i, (o => List(Checked.Issue(e))) => Try(o, List(Checked.Issue(e)))
	parse_with! = |s, v, more!|
		match (s.run)(v).to_try() {
			Ok(o) => settle(o, more!(o))
			Err(is) => Err(is)
		}

	## A step that may fail: the base of every transform that can reject.
	try_map : Schema(i, o, e), (o -> Try(p, Checked.Code(e))) -> Schema(i, p, e)
	try_map = |s, f| {
		run: |v| {
			c = (s.run)(v)
			match c.out {
				Ok(o) =>
					match f(o) {
						Ok(p) => { out: Ok(p), hints: c.hints }
						Err(code) => { out: Err([{ path: "", code }]), hints: c.hints }
					}
				Err(is) => { out: Err(is), hints: c.hints }
			}
		},
	}

	map : Schema(i, o, e), (o -> p) -> Schema(i, p, e)
	map = |s, f| { run: |v| (s.run)(v).map(f) }

	## A rule over the whole output, reported where the rule says: one issue at `confirm`, or
	## several, or none. It runs only when the schema itself passed.
	refine : Schema(i, o, e), (o -> List(Checked.Issue(e))) -> Schema(i, o, e)
	refine = |s, f| {
		run: |v| {
			c = (s.run)(v)
			match c.out {
				Ok(o) =>
					match f(o) {
						[] => c
						issues => { ..c, out: Err(issues) }
					}
				Err(_) => c
			}
		},
	}
}

# The output, or the issues `more!` found after it.
settle : o, List(Checked.Issue(e)) -> Try(o, List(Checked.Issue(e)))
settle = |o, found|
	match found {
		[] => Ok(o)
		_ => Err(found)
	}

expect settle(7, []) == Ok(7)
expect settle(7, [{ path: "n", code: Required }]) == Err([{ path: "n", code: Required }])
