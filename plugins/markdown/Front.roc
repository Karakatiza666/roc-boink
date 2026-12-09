## The front matter of a markdown page: lines of YAML between a `---` line at the start of
## the file and the next `---` line. The plugin reads them into `meta`, a typed Roc record
## in the page's `<script module>`. It reads a small subset of YAML 1.2; anything else is
## the error FRONT MATTER at its line, never a silent drop.
##
## | Line | Gives |
## |---|---|
## | `key: "text"` or `key: 'text'` | `key : Str`. In `"..."` the escapes are `\"`, `\\`, `\n` and `\t`; in `'...'`, `''` is a quote |
## | `key: text` (plain) | `key : Str`, the text up to a ` #` comment, trimmed |
## | `key: true`, `key: false` | `key : Bool` |
## | `key: 12`, `key: -3` | `key : I64` |
## | `key: 1.5`, `key: -0.25` | `key : Dec` |
## | `key: [a, "b c"]`, `key: []` | `key : List(Str)`, on one line |
## | `key:` then lines `- a` | `key : List(Str)`, one item a line (indented or not) |
## | blank lines, `# comment` lines, ` # comment` after a value | nothing |
##
## A key is a Roc field name: a lowercase letter, then lowercase letters, digits and `_`,
## not a Roc keyword, and not used twice. Errors: other key forms, nested maps, indented
## lines that are not list items, multi-line values (`|`, `>`), anchors, aliases and tags
## (`&`, `*`, `!`), `null` and `~`, `True` and other case forms of `true`, `false` and
## `null`, numbers in other forms (`0x1F`, `1e3`, `.5`, `+1`, `.inf`), and a list item
## that is not a string.
import Out

Front :: [].{

	## A field of `meta`: its key, the byte offset of the key, its Roc type and its value
	## as Roc text.
	Field : { key : Str, at : U64, type : Str, value : Str }

	## The front matter of a file: `found` (the file starts with a `---` line), its fields,
	## the offset where the markdown starts after it, and its errors.
	Read : { found : Bool, fields : List(Field), end : U64, errs : List(Out.Err) }

	## The front matter at the start of `src`.
	read : List(U8) -> Read
	read = |src| {
		ls = lines(src)
		none = { found: Bool.False, fields: [], end: 0, errs: [] }
		match ls.first() {
			Ok(l0) if is_fence(src, l0) =>
				match ls.drop_first(1).find_first_index(|l| is_fence(src, l)) {
					Ok(i) => {
						end = (ls.get(i + 2) |> Try.map_ok(|l| l.s)) ?? src.len()
						body(src, ls.sublist({ start: 1, len: i }), end)
					}
					Err(_) =>
						{
							found: Bool.True,
							fields: [],
							end: src.len(),
							errs: [{ at: 0, title: "FRONT MATTER", text: "This `---` line starts front matter, but no `---` line ends it. Add a `---` line after the last `key: value` line." }],
						}
				}
			_ => none
		}
	}

	## The type line of `meta`.
	type_line : List(Field) -> Str
	type_line = |fields| {
		inner = fields.map(|f| "${f.key} : ${f.type}") |> Str.join_with(", ")
		if (fields.is_empty()) "meta : {}" else "meta : { ${inner} }"
	}

	## A field in the value of `meta`: `key: value`.
	value : Field -> Str
	value = |f| "${f.key}: ${f.value}"
}

Line : { s : U64, e : U64 }

## The lines of the text: byte ranges without the line ending (LF or CR LF), and the
## offset of the next line.
lines : List(U8) -> List(Line)
lines = |src| {
	var $out = []
	var $s = 0
	var $i = 0
	n = src.len()
	while $i < n {
		if byte(src, $i) == '\n' {
			e = if ($i > $s and byte(src, $i - 1) == '\r') $i - 1 else $i
			$out = $out.append({ s: $s, e })
			$s = $i + 1
		}
		$i = $i + 1
	}
	if $s < n {
		e = if (byte(src, n - 1) == '\r') n - 1 else n
		$out = $out.append({ s: $s, e })
	}
	$out
}

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

is_ws : U8 -> Bool
is_ws = |b| b == ' ' or b == '\t'

## A line `---`, with nothing after it but spaces.
is_fence : List(U8), Line -> Bool
is_fence = |src, l| {
	t = src.sublist({ start: l.s, len: l.e - l.s })
	t.starts_with("---".to_utf8()) and t.drop_first(3).all(is_ws)
}

## The list that a `key:` line with no value starts: its key, where, and its items.
Pending : { key : Str, at : U64, items : List(Str) }

St : { fields : List(Field), pending : [None, Some(Pending)], errs : List(Out.Err) }

err : St, U64, Str -> St
err = |st, at, text| { ..st, errs: st.errs.append({ at, title: "FRONT MATTER", text }) }

## The lines between the two `---` lines.
body : List(U8), List(Line), U64 -> Front.Read
body = |src, ls, end| {
	st = ls.fold({ fields: [], pending: None, errs: [] }, |acc, l| line(acc, src, l))
	done = flush(st)
	{ found: Bool.True, fields: done.fields, end, errs: done.errs }
}

## The list of a `key:` line ends: it is a field, or an error when it has no item.
flush : St -> St
flush = |st|
	match st.pending {
		None => st
		Some(p) =>
			if p.items.is_empty() {
				err({ ..st, pending: None }, p.at, "`${p.key}` has no value. The front matter has no null: give a value, or leave the key out.")
			} else {
				{ ..st, pending: None, fields: st.fields.append({ key: p.key, at: p.at, type: "List(Str)", value: list(p.items) }) }
			}
	}

line : St, List(U8), Line -> St
line = |st, src, l| {
	t = src.sublist({ start: l.s, len: l.e - l.s })
	ind = t.find_first_index(|b| !is_ws(b)) ?? t.len()
	first = byte(t, ind)
	if ind == t.len() or first == '#' {
		st
	} else if t.take_first(ind).contains('\t') {
		err(st, l.s, "A tab in the indentation. The front matter is indented with spaces only.")
	} else if first == '-' and (ind + 1 == t.len() or is_ws(byte(t, ind + 1))) {
		item(st, t, l.s, ind)
	} else if ind > 0 {
		err(flush(st), l.s + ind, "An indented line that is not a list item `- text`. The front matter has no nested maps and no values on more than one line.")
	} else {
		key_line(flush(st), t, l.s)
	}
}

## A block list item `- text` of the `key:` line before it.
item : St, List(U8), U64, U64 -> St
item = |st, t, at, ind|
	match st.pending {
		None => err(st, at + ind, "A list item with no `key:` line before it. Write `key:` on the line before the first `- item`.")
		Some(p) => {
			v = skip_ws(t, ind + 1)
			if v == t.len() or byte(t, v) == '#' {
				err(st, at + ind, "An empty list item. A list item is a string: write `- text`.")
			} else {
				match string_item(t, v, Bool.False) {
					Ok(got) =>
						if rest_ok(t, got.next) {
							{ ..st, pending: Some({ ..p, items: p.items.append(got.value) }) }
						} else {
							err(st, at + got.next, "Text after the list item. Put the whole item in quotes.")
						}
					Err((i, text)) => err(st, at + i, text)
				}
			}
		}
	}

## A `key: value` line.
key_line : St, List(U8), U64 -> St
key_line = |st, t, at| {
	colon = colon_at(t)
	if colon == t.len() {
		err(st, at, "This line is not `key: value`. The front matter reads keys with values, list items and comments.")
	} else {
		key = Str.from_utf8_lossy(t.take_first(colon))
		v = skip_ws(t, colon + 1)
		if !is_field(t.take_first(colon)) {
			err(st, at, "`${key}` is not a Roc field name. A key of the front matter is a field of `meta`: a lowercase letter, then lowercase letters, digits and `_`, and not a Roc keyword.")
		} else if st.fields.any(|f| f.key == key) {
			err(st, at, "`${key}` is a second time in the front matter. Each key is one field of `meta`.")
		} else if v == t.len() or byte(t, v) == '#' {
			{ ..st, pending: Some({ key, at, items: [] }) }
		} else if byte(t, v) == '[' {
			match flow(t, v + 1) {
				Ok((items, next)) =>
					if rest_ok(t, next) {
						{ ..st, fields: st.fields.append({ key, at, type: "List(Str)", value: list(items) }) }
					} else {
						err(st, at + next, "Text after the `]` of the list. A list is one `[...]` on the line.")
					}
				Err((i, text)) => err(st, at + i, text)
			}
		} else {
			match scalar(t, v, Bool.False) {
				Ok(got) =>
					if rest_ok(t, got.next) {
						{ ..st, fields: st.fields.append({ key, at, type: got.type, value: got.value }) }
					} else {
						err(st, at + got.next, "Text after the value. Put the whole value in quotes.")
					}
				Err((i, text)) => err(st, at + i, text)
			}
		}
	}
}

## The offset of the `:` that ends the key: the first `:` before a space or the line end
## (the line's length when there is none).
colon_at : List(U8) -> U64
colon_at = |t| {
	var $i = 0
	var $at = t.len()
	while $i < t.len() {
		if byte(t, $i) == ':' and ($i + 1 == t.len() or is_ws(byte(t, $i + 1))) {
			$at = $i
			break
		}
		$i = $i + 1
	}
	$at
}

keywords : List(Str)
keywords = ["and", "as", "break", "crash", "dbg", "else", "expect", "exposing", "for", "if", "import", "in", "match", "module", "or", "package", "platform", "return", "var", "where", "while"]

## A Roc field name: `[a-z][a-z0-9_]*`, not a keyword.
is_field : List(U8) -> Bool
is_field = |k|
	match k {
		[first, .. as rest] =>
			first >= 'a'
				and first <= 'z'
				and rest.all(|b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '_')
				and !keywords.contains(Str.from_utf8_lossy(k))
		[] => Bool.False
	}

skip_ws : List(U8), U64 -> U64
skip_ws = |t, i| {
	var $i = i
	while $i < t.len() and is_ws(byte(t, $i)) {
		$i = $i + 1
	}
	$i
}

## After a value: only spaces, or spaces and a `#` comment.
rest_ok : List(U8), U64 -> Bool
rest_ok = |t, i| {
	j = skip_ws(t, i)
	j == t.len() or (byte(t, j) == '#' and j > i)
}

## A value: its Roc type, its Roc text and the offset after it.
Got : { type : Str, value : Str, next : U64 }

## A scalar at `i`. `flow`: in a `[...]` list, where `,` and `]` end a plain value. Errors
## are an offset in the line and a message.
scalar : List(U8), U64, Bool -> Try(Got, (U64, Str))
scalar = |t, i, flow_on| {
	b = byte(t, i)
	if b == '"' {
		double(t, i)
	} else if b == '\'' {
		single(t, i)
	} else if b == '[' {
		Err((i, "A list in a list. A list holds strings only."))
	} else if b == '{' {
		Err((i, "A map in braces. The front matter has no maps: write each field as its own `key: value` line."))
	} else if b == '|' or b == '>' {
		Err((i, "A value on more than one line (`|`, `>`). Write the value on one line, in quotes."))
	} else if b == '&' or b == '*' or b == '!' {
		Err((i, "An anchor, alias or tag (`&`, `*`, `!`). The front matter does not read them: write the value itself."))
	} else if "%@`?:,]}".to_utf8().contains(b) or (b == '-' and (i + 1 == t.len() or is_ws(byte(t, i + 1)))) {
		Err((i, "A value that starts with `${Str.from_utf8_lossy([b])}`, which YAML reserves. Put the value in quotes."))
	} else {
		plain(t, i, flow_on)
	}
}

## A plain scalar: text, `true`, `false`, an integer or a decimal.
plain : List(U8), U64, Bool -> Try(Got, (U64, Str))
plain = |t, i, flow_on| {
	var $j = i
	var $bad = None
	while $j < t.len() {
		c = byte(t, $j)
		if c == '#' and $j > 0 and is_ws(byte(t, $j - 1)) {
			break
		} else if flow_on and (c == ',' or c == ']') {
			break
		} else if flow_on and (c == '[' or c == '{' or c == '}') {
			$bad = Some($j)
			break
		} else if c == ':' and ($j + 1 == t.len() or is_ws(byte(t, $j + 1)) or (flow_on and (byte(t, $j + 1) == ',' or byte(t, $j + 1) == ']'))) {
			$bad = Some($j)
			break
		}
		$j = $j + 1
	}
	var $e = $j
	while $e > i and is_ws(byte(t, $e - 1)) {
		$e = $e - 1
	}
	text = t.sublist({ start: i, len: $e - i })
	s = Str.from_utf8_lossy(text)
	match $bad {
		Some(at) => Err((at, "A `${Str.from_utf8_lossy([byte(t, at)])}` in a value without quotes. Put the value in quotes."))
		None =>
			if s == "true" or s == "false" {
				Ok({ type: "Bool", value: if (s == "true") "Bool.True" else "Bool.False", next: $e })
			} else if ["null", "Null", "NULL", "~"].contains(s) {
				Err((i, "`${s}` is null. The front matter has no null: give a value, or leave the key out."))
			} else if ["True", "TRUE", "False", "FALSE"].contains(s) {
				Err((i, "`${s}`: write `true` or `false` for a Bool, or put the text in quotes."))
			} else if is_int(text) {
				match I64.from_str(s) {
					Ok(n) => Ok({ type: "I64", value: n.to_str(), next: $e })
					Err(_) => Err((i, "`${s}` does not fit in an I64. Put it in quotes for text."))
				}
			} else if is_dec(text) {
				match Dec.from_str(s) {
					Ok(d) => Ok({ type: "Dec", value: d.to_str(), next: $e })
					Err(_) => Err((i, "`${s}` does not fit in a Dec. Put it in quotes for text."))
				}
			} else if looks_numeric(text) {
				Err((i, "`${s}` is a number in a form that the front matter does not read. It reads `12`, `-3`, `1.5` and `-0.25`; put other text in quotes."))
			} else {
				Ok({ type: "Str", value: roc_str(text), next: $e })
			}
	}
}

digits : List(U8) -> Bool
digits = |d| !d.is_empty() and d.all(|b| b >= '0' and b <= '9')

## `-?[0-9]+`
is_int : List(U8) -> Bool
is_int = |t|
	match t {
		['-', .. as rest] => digits(rest)
		_ => digits(t)
	}

## `-?[0-9]+.[0-9]+`
is_dec : List(U8) -> Bool
is_dec = |t| {
	u = match t {
		['-', .. as rest] => rest
		_ => t
	}
	match u.find_first_index(|b| b == '.') {
		Ok(p) => digits(u.take_first(p)) and digits(u.drop_first(p + 1))
		Err(_) => Bool.False
	}
}

## A plain value that YAML 1.2 would read as a number: a digit first, or `+`, `-` or `.`
## then a digit, or `.inf` and `.nan` in their forms.
looks_numeric : List(U8) -> Bool
looks_numeric = |t| {
	is_digit = |b| b >= '0' and b <= '9'
	u = match t {
		['+', .. as rest] | ['-', .. as rest] => rest
		_ => t
	}
	match u {
		[b, ..] if is_digit(b) => Bool.True
		['.', b, ..] if is_digit(b) => Bool.True
		_ => [".inf", ".Inf", ".INF", ".nan", ".NaN", ".NAN"].contains(Str.from_utf8_lossy(u))
	}
}

## `"..."`, with the escapes `\"`, `\\`, `\n`, `\t`.
double : List(U8), U64 -> Try(Got, (U64, Str))
double = |t, i| {
	var $j = i + 1
	var $out = []
	var $res = Err((i, "A `\"` string with no closing `\"` on its line. A value is one line."))
	while $j < t.len() {
		c = byte(t, $j)
		if c == '"' {
			$res = Ok({ type: "Str", value: roc_str($out), next: $j + 1 })
			break
		} else if c == '\\' {
			n = byte(t, $j + 1)
			if n == '"' or n == '\\' {
				$out = $out.append(n)
			} else if n == 'n' {
				$out = $out.append('\n')
			} else if n == 't' {
				$out = $out.append('\t')
			} else {
				$res = Err(($j, "The escape `\\${Str.from_utf8_lossy([n])}`. In a `\"` string the front matter reads `\\\"`, `\\\\`, `\\n` and `\\t`."))
				break
			}
			$j = $j + 2
		} else {
			$out = $out.append(c)
			$j = $j + 1
		}
	}
	$res
}

## `'...'`, where `''` is a quote.
single : List(U8), U64 -> Try(Got, (U64, Str))
single = |t, i| {
	var $j = i + 1
	var $out = []
	var $res = Err((i, "A `'` string with no closing `'` on its line. A value is one line."))
	while $j < t.len() {
		c = byte(t, $j)
		if c == '\'' and byte(t, $j + 1) == '\'' {
			$out = $out.append('\'')
			$j = $j + 2
		} else if c == '\'' {
			$res = Ok({ type: "Str", value: roc_str($out), next: $j + 1 })
			break
		} else {
			$out = $out.append(c)
			$j = $j + 1
		}
	}
	$res
}

## A list item: a string.
string_item : List(U8), U64, Bool -> Try(Got, (U64, Str))
string_item = |t, i, flow_on| {
	got = scalar(t, i, flow_on)?
	if got.type == "Str" {
		Ok(got)
	} else {
		text = Str.from_utf8_lossy(t.sublist({ start: i, len: got.next - i })).trim()
		Err((i, "A list holds strings only. Put `${text}` in quotes: `\"${text}\"`."))
	}
}

## The items of a `[...]` list from `i` (after the `[`), and the offset after the `]`.
flow : List(U8), U64 -> Try((List(Str), U64), (U64, Str))
flow = |t, i| {
	var $j = skip_ws(t, i)
	var $items = []
	var $res = Err((i - 1, "A `[` list that does not end on its line. Write the list on one line: `[a, b]`."))
	if byte(t, $j) == ']' {
		$res = Ok(([], $j + 1))
	} else {
		while $j < t.len() {
			if byte(t, $j) == ',' or byte(t, $j) == ']' {
				$res = Err(($j, "An empty item in the list."))
				break
			}
			match string_item(t, $j, Bool.True) {
				Ok(got) => {
					$items = $items.append(got.value)
					k = skip_ws(t, got.next)
					c = byte(t, k)
					if c == ']' {
						$res = Ok(($items, k + 1))
						break
					} else if c == ',' {
						$j = skip_ws(t, k + 1)
					} else if k >= t.len() {
						break
					} else {
						$res = Err((k, "Text after a list item. Put the item in quotes, and separate items with `,`."))
						break
					}
				}
				Err(e) => {
					$res = Err(e)
					break
				}
			}
		}
	}
	$res
}

## A Roc list of string literals.
list : List(Str) -> Str
list = |items| {
	inner = Str.join_with(items, ", ")
	"[${inner}]"
}

## A Roc string literal of the bytes.
roc_str : List(U8) -> Str
roc_str = |bytes| {
	esc = bytes.fold(
		[],
		|acc, b|
			if b == '"' or b == '\\' or b == '$' {
				acc.append('\\').append(b)
			} else if b == '\n' {
				acc.append('\\').append('n')
			} else if b == '\t' {
				acc.append('\\').append('t')
			} else {
				acc.append(b)
			},
	)
	"\"${Str.from_utf8_lossy(esc)}\""
}

fm : Str -> Front.Read
fm = |s| Front.read(s.to_utf8())

fields : Str -> List((Str, Str, Str))
fields = |s| fm(s).fields.map(|f| (f.key, f.type, f.value))

errs : Str -> List(U64)
errs = |s| fm(s).errs.map(|e| e.at)

expect fm("# T\n").found == Bool.False
expect fields("---\ntitle: Counter notes # a comment\n---\n# T\n") == [("title", "Str", "\"Counter notes\"")]
expect fm("---\ntitle: a\n---\n# T\n").end == 17
expect fields("---\na: \"x \\\"y\\\" $z\"\nb: 'it''s'\nc: true\nd: -12\ne: 1.50\n---\n") == [("a", "Str", "\"x \\\"y\\\" \\$z\""), ("b", "Str", "\"it's\""), ("c", "Bool", "Bool.True"), ("d", "I64", "-12"), ("e", "Dec", "1.5")]
expect fields("---\ntags: [a, \"b c\"]\nnone: []\nmore:\n  - x\n- 'y'\n\n# c\n---\n") == [("tags", "List(Str)", "[\"a\", \"b c\"]"), ("none", "List(Str)", "[]"), ("more", "List(Str)", "[\"x\", \"y\"]")]
expect Front.type_line([{ key: "a", at: 0, type: "Str", value: "\"x\"" }, { key: "n", at: 0, type: "I64", value: "1" }]) == "meta : { a : Str, n : I64 }"
expect errs("---\na: b\n") == [0]
expect errs("---\nTitle: x\n---\n") == [4]
expect errs("---\na: 1\na: 2\n---\n") == [9]
expect errs("---\na:\n  b: c\n---\n") == [4, 9]
expect errs("---\na: null\nb: True\nc: 0x1F\nd: |\ne: &x y\nf: [1]\ng: {a: 1}\nh: a: b\n---\n") == [7, 15, 23, 31, 36, 45, 51, 62]
expect errs("---\nif: x\nmy-key: y\n---\n") == [4, 10]
expect errs("---\n- a\n---\n") == [4]
expect errs("---\na: [x, y\n---\n") == [7]
