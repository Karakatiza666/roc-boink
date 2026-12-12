import Checked
import Schema

## The checks of a typed value that cannot be malformed: a checkbox `Bool`, a select's tag, a
## range number. `Value.new({}).accepted()` is a checkbox that must be on; `required()` is a
## select with a placeholder, `Try(x, [None])`, whose output is the chosen `x`. Each rule wraps
## the one before it, so a rule an app does not use is not compiled.
Value(a, e) := { run : a -> Checked(a, e) }.{

	new : {} -> Value(a, e)
	new = |{}| { run: |v| { out: Ok(v), hints: [Checked.blank({})] } }

	## The base of every rule: `r` tests the value and notes itself in the hint.
	step : Value(a, e), Checked.Rule(a, e) -> Value(a, e)
	step = |t, r| { run: |v| (t.run)(v).apply(r) }

	## A `Bool` that must be true (terms accepted): `Required` when it is not.
	accepted : Value(Bool, e) -> Value(Bool, e)
	accepted = |t| t.step({ test: |b| if (b) Ok(b) else Err(Required), note: |h| { ..h, required: Bool.True } })

	## One of `options`: `NotOneOf` (with the options as text) otherwise.
	one_of : Value(a, e), List(a) -> Value(a, e) where [a.to_str : a -> Str, a.is_eq : a, a -> Bool]
	one_of = |t, options| t.step({ test: |x| if (options.contains(x)) Ok(x) else Err(NotOneOf(options.map(|o| o.to_str()))), note: |h| h })

	## The app's own rule: `check(|n| n % 2 == 0, Odd)` gives `Custom(Odd)`.
	check : Value(a, e), (a -> Bool), e -> Value(a, e)
	check = |t, ok, e| t.step({ test: |x| if (ok(x)) Ok(x) else Err(Custom(e)), note: |h| h })

	## The value after the rules, or the first issue.
	parse : Value(a, e), a -> Try(a, List(Checked.Issue(e)))
	parse = |t, v| (t.run)(v).to_try()

	## `parse` with the field's hint.
	report : Value(a, e), a -> Checked.Report(a, e)
	report = |t, v| (t.run)(v).report()

	## Check `v` as the field `key` of a record.
	at : Value(a, e), Str, a -> Checked(a, e)
	at = |t, key, v| (t.run)(v).under(key)

	## As a `Schema`, for `list`, `map` and `try_map`.
	schema : Value(a, e) -> Schema(a, a, e)
	schema = |t| Schema.object(t.run)

	## A select with a placeholder: `Err(None)` is `Required`, `Ok(x)` goes through the rules
	## and gives `x`.
	required : Value(Try(x, [None]), e) -> Schema(Try(x, [None]), x, e)
	required = |t|
		Schema.object(
			|v| {
				c = (t.run)(v)
				hints = c.hints.map(|h| { ..h, required: Bool.True })
				match c.out {
					Err(is) => { out: Err(is), hints }
					Ok(Ok(x)) => { out: Ok(x), hints }
					Ok(Err(None)) => { out: Err([{ path: "", code: Required }]), hints }
				}
			},
		)

	list : Value(a, e), (a, U64 -> Str) -> Schema(List(a), List(a), e)
	list = |t, key_of| t.schema().list(key_of)

	map : Value(a, e), (a -> p) -> Schema(a, p, e)
	map = |t, f| t.schema().map(f)

	try_map : Value(a, e), (a -> Try(p, Checked.Code(e))) -> Schema(a, p, e)
	try_map = |t, f| t.schema().try_map(f)
}
