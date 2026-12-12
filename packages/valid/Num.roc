import Checked
import Schema

## A number field's checks: `Num.new({}).min(13).max(130)`. The input is an `Entry(n)`, what a
## number or date input holds: `Err(Empty)` is `Required`, `Err(Bad(_))` is `Malformed`. `n` is
## any ordered type with `to_str`: `U8` to `I128`, `Dec`, `F64`, `Date`, `Time`. Each rule wraps
## the one before it, so a rule an app does not use is not compiled.
Num(n, e) := { run : Checked.Entry(n) -> Checked(n, e) }.{

	new : {} -> Num(n, e)
	new = |{}|
		{
			run: |entry| {
				out =
					match entry {
						Err(Empty) => Err([{ path: "", code: Required }])
						Err(Bad(_)) => Err([{ path: "", code: Malformed }])
						Ok(v) => Ok(v)
					}
				{ out, hints: [{ ..Checked.blank({}), required: Bool.True }] }
			},
		}

	## The base of every rule: `r` tests the value and notes itself in the hint.
	rule : Num(n, e), Checked.Rule(n, e) -> Num(n, e)
	rule = |x, r| { run: |entry| (x.run)(entry).apply(r) }

	min : Num(n, e), n -> Num(n, e) where [n.is_lt : n, n -> Bool, n.to_str : n -> Str]
	min = |x, lo| x.rule({ test: |v| if (v < lo) Err(Below(lo.to_str())) else Ok(v), note: |h| { ..h, min: lo.to_str() } })

	max : Num(n, e), n -> Num(n, e) where [n.is_lt : n, n -> Bool, n.to_str : n -> Str]
	max = |x, hi| x.rule({ test: |v| if (hi < v) Err(Above(hi.to_str())) else Ok(v), note: |h| { ..h, max: hi.to_str() } })

	## A multiple of `s` (`step(5)`: 0, 5, 10), `NotStep` otherwise; the hint's `step` is `s`. A
	## step of zero allows every value. Needs `rem_by`, so `Date` and `Time` have no `step`.
	step : Num(n, e), n -> Num(n, e) where [n.rem_by : n, n -> n, n.is_zero : n -> Bool, n.to_str : n -> Str]
	step = |x, s| x.rule({ test: |v| if (s.is_zero() or v.rem_by(s).is_zero()) Ok(v) else Err(NotStep(s.to_str())), note: |h| { ..h, step: s.to_str() } })

	## The app's own rule: `check(|n| n % 2 == 0, Odd)` gives `Custom(Odd)`.
	check : Num(n, e), (n -> Bool), e -> Num(n, e)
	check = |x, ok, e| x.rule({ test: |v| if (ok(v)) Ok(v) else Err(Custom(e)), note: |h| h })

	## The number after the rules, or the first issue.
	parse : Num(n, e), Checked.Entry(n) -> Try(n, List(Checked.Issue(e)))
	parse = |x, entry| (x.run)(entry).to_try()

	## `parse` with the field's hint.
	report : Num(n, e), Checked.Entry(n) -> Checked.Report(n, e)
	report = |x, entry| (x.run)(entry).report()

	## Check `entry` as the field `key` of a record.
	at : Num(n, e), Str, Checked.Entry(n) -> Checked(n, e)
	at = |x, key, entry| (x.run)(entry).under(key)

	## As a `Schema`, for `list`, `map` and `try_map`.
	schema : Num(n, e) -> Schema(Checked.Entry(n), n, e)
	schema = |x| Schema.object(x.run)

	## An empty entry is `Err(Missing)`; any other goes through the rules.
	optional : Num(n, e) -> Schema(Checked.Entry(n), Try(n, [Missing]), e)
	optional = |x|
		Schema.object(
			|entry| {
				c = (x.run)(entry)
				hints = c.hints.map(|h| { ..h, required: Bool.False })
				match entry {
					Err(Empty) => { out: Ok(Err(Missing)), hints }
					_ => { out: c.out.map_ok(|v| Ok(v)), hints }
				}
			},
		)

	list : Num(n, e), (Checked.Entry(n), U64 -> Str) -> Schema(List(Checked.Entry(n)), List(n), e)
	list = |x, key_of| x.schema().list(key_of)

	map : Num(n, e), (n -> p) -> Schema(Checked.Entry(n), p, e)
	map = |x, f| x.schema().map(f)

	try_map : Num(n, e), (n -> Try(p, Checked.Code(e))) -> Schema(Checked.Entry(n), p, e)
	try_map = |x, f| x.schema().try_map(f)
}
