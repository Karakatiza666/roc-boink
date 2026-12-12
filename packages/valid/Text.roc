import Checked
import Schema

## A text field's checks: `Text.new({}).trim().min_len(2).email()`. Each rule wraps the one
## before it, so the rules run in order and the first that fails is the field's issue, and a
## rule an app does not use is not compiled. `min_len(n)` reports `Required` on an empty text,
## so `required()` is for fields with no length rule.
Text(e) := { run : Str -> Checked(Str, e) }.{

	new : {} -> Text(e)
	new = |{}| { run: |v| { out: Ok(v), hints: [Checked.blank({})] } }

	## The base of every rule: `r` tests the value and notes itself in the hint.
	rule : Text(e), Checked.Rule(Str, e) -> Text(e)
	rule = |t, r| { run: |v| (t.run)(v).apply(r) }

	trim : Text(e) -> Text(e)
	trim = |t| t.rule({ test: |s| Ok(s.trim()), note: |h| h })

	lower : Text(e) -> Text(e)
	lower = |t| t.rule({ test: |s| Ok(s.with_ascii_lowercased()), note: |h| h })

	required : Text(e) -> Text(e)
	required = |t| t.rule({ test: |s| if (s.is_empty()) Err(Required) else Ok(s), note: |h| { ..h, required: Bool.True } })

	min_len : Text(e), U64 -> Text(e)
	min_len = |t, n|
		t.rule({
			test: |s| if (chars(s) < n) Err(if (s.is_empty()) Required else TooShort(n)) else Ok(s),
			note: |h| { ..h, required: h.required or n > 0, min_len: h.min_len.max(n) },
		})

	max_len : Text(e), U64 -> Text(e)
	max_len = |t, n|
		t.rule({
			test: |s| if (chars(s) > n) Err(TooLong(n)) else Ok(s),
			note: |h| { ..h, max_len: if (h.max_len == 0) n else h.max_len.min(n) },
		})

	email : Text(e) -> Text(e)
	email = |t| t.rule({ test: |s| if (is_email(s)) Ok(s) else Err(NotEmail), note: |h| h })

	## An absolute URL with a host (`https://example.com/a`): a scheme, `://`, a host, no space.
	url : Text(e) -> Text(e)
	url = |t| t.rule({ test: |s| if (is_url(s)) Ok(s) else Err(NotUrl), note: |h| h })

	one_of : Text(e), List(Str) -> Text(e)
	one_of = |t, xs| t.rule({ test: |s| if (xs.contains(s)) Ok(s) else Err(NotOneOf(xs)), note: |h| h })

	## The app's own rule: `check(|s| !s.contains(" "), HasSpace)` gives `Custom(HasSpace)`.
	check : Text(e), (Str -> Bool), e -> Text(e)
	check = |t, ok, e| t.rule({ test: |s| if (ok(s)) Ok(s) else Err(Custom(e)), note: |h| h })

	## The text after the rules, or the first issue.
	parse : Text(e), Str -> Try(Str, List(Checked.Issue(e)))
	parse = |t, v| (t.run)(v).to_try()

	## `parse` with the field's hint.
	report : Text(e), Str -> Checked.Report(Str, e)
	report = |t, v| (t.run)(v).report()

	## Check `v` as the field `key` of a record.
	at : Text(e), Str, Str -> Checked(Str, e)
	at = |t, key, v| (t.run)(v).under(key)

	## As a `Schema`, for `list`, `map` and `try_map`.
	schema : Text(e) -> Schema(Str, Str, e)
	schema = |t| Schema.object(t.run)

	## A text that is empty after trimming is `Err(Missing)`; any other goes through the rules.
	optional : Text(e) -> Schema(Str, Try(Str, [Missing]), e)
	optional = |t|
		Schema.object(
			|v| {
				c = (t.run)(v)
				hints = c.hints.map(|h| { ..h, required: Bool.False })
				if (v.trim().is_empty()) { out: Ok(Err(Missing)), hints } else { out: c.out.map_ok(|s| Ok(s)), hints }
			},
		)

	list : Text(e), (Str, U64 -> Str) -> Schema(List(Str), List(Str), e)
	list = |t, key_of| t.schema().list(key_of)

	map : Text(e), (Str -> p) -> Schema(Str, p, e)
	map = |t, f| t.schema().map(f)

	try_map : Text(e), (Str -> Try(p, Checked.Code(e))) -> Schema(Str, p, e)
	try_map = |t, f| t.schema().try_map(f)
}

# Code points (bytes that do not continue a UTF-8 sequence).
chars : Str -> U64
chars = |t| t.to_utf8().count_if(|b| b.bitwise_and(0xC0) != 0x80)

# The browser's rule for `type="email"`, without the character classes: one `@`, a non-empty
# local part, a domain of non-empty dot-separated labels, no space.
is_email : Str -> Bool
is_email = |t|
	match t.split_on("@") {
		[local, domain] => !local.is_empty() and !domain.is_empty() and domain.split_on(".").all(|l| !l.is_empty()) and !t.contains(" ")
		_ => Bool.False
	}

# The scheme (a letter, then letters, digits, `+`, `-`, `.`), `://`, and a host that is not empty
# (the text after `://` does not start with `/`, `?` or `#`), with no space anywhere.
is_url : Str -> Bool
is_url = |t|
	match t.split_first("://") {
		Ok({ before, after }) => {
			letter = |b| (b >= 97 and b <= 122) or (b >= 65 and b <= 90)
			scheme = before.to_utf8()
			head = scheme.first().map_ok(letter) == Ok(Bool.True)
			rest = scheme.all(|b| letter(b) or (b >= 48 and b <= 57) or b == 43 or b == 45 or b == 46)
			host = !after.is_empty() and !after.starts_with("/") and !after.starts_with("?") and !after.starts_with("#")
			head and rest and host and !t.contains(" ")
		}
		Err(_) => Bool.False
	}
