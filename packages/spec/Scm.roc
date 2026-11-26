## The s-expression reader of `.scm` specs (docs/BOINK_SPECS.md 3, 4).
##
## A spec file is one s-expression. Atoms are bare words, quoted strings,
## integers, decimals (with a `.`, for fractions and pixels) and `true` or
## `false`; `;` starts a comment to the line end. Every malformed form is an
## `Err` naming its line and column (one-based; a column counts characters).
## The reader and its messages follow roc-signals' `platform/Scm.roc`.
## `Step.parse` gives the forms their meaning.
Scm := [].{

	## A source position, one-based.
	Pos : { line : U64, column : U64 }

	## A parse failure at a position.
	Problem : { pos : Pos, message : Str }

	## One s-expression with the position of its first character.
	Sx := [Sym(Str, Pos), Str(Str, Pos), Int(I64, Pos), Num(Dec, Pos), Bool(Bool, Pos), List(List(Sx), Pos)].{
		is_eq : _
	}

	## `LINE:COLUMN: message`, the form every tool prints after the file name.
	describe : Problem -> Str
	describe = |p| "${p.pos.line.to_str()}:${p.pos.column.to_str()}: ${p.message}"

	# ---------------------------------------------------------------- reader

	## A reader cursor: the source bytes, the byte offset and the position.
	R : { bytes : List(U8), at : U64, line : U64, column : U64 }

	## Read exactly one top-level s-expression.
	read_one : Str -> Try(Sx, Problem)
	read_one = |text| {
		r0 = Scm.skip_trivia({ bytes: text.to_utf8(), at: 0, line: 1, column: 1 })
		if r0.at >= r0.bytes.len() {
			return Err({ pos: Scm.here(r0), message: "expected one s-expression" })
		}
		(sx, r1) = Scm.read_expr(r0)?
		r2 = Scm.skip_trivia(r1)
		if r2.at < r2.bytes.len() {
			return Err({ pos: Scm.here(r2), message: "expected exactly one top-level s-expression" })
		}
		Ok(sx)
	}

	here : R -> Pos
	here = |r| { line: r.line, column: r.column }

	peek : R -> Try(U8, [End])
	peek = |r| r.bytes.get(r.at).map_err(|_| End)

	## Step over one byte. A UTF-8 continuation byte does not start a column.
	advance : R -> R
	advance = |r|
		match r.bytes.get(r.at) {
			Ok('\n') => { ..r, at: r.at + 1, line: r.line + 1, column: 1 }
			Ok(b) if b >= 0x80 and b < 0xC0 => { ..r, at: r.at + 1 }
			_ => { ..r, at: r.at + 1, column: r.column + 1 }
		}

	## Whitespace and `;` comments.
	skip_trivia : R -> R
	skip_trivia = |r0| {
		var $r = r0
		var $in_comment = Bool.False
		while $r.at < $r.bytes.len() {
			b = Scm.peek($r) ?? 0
			if $in_comment {
				if b == '\n' {
					$in_comment = Bool.False
				}
				$r = Scm.advance($r)
			} else if b == ' ' or b == '\t' or b == '\r' or b == '\n' {
				$r = Scm.advance($r)
			} else if b == ';' {
				$in_comment = Bool.True
				$r = Scm.advance($r)
			} else {
				return $r
			}
		}
		$r
	}

	read_expr : R -> Try((Sx, R), Problem)
	read_expr = |r0| {
		r = Scm.skip_trivia(r0)
		match Scm.peek(r) {
			Err(End) => Err({ pos: Scm.here(r), message: "unexpected end of file" })
			Ok('(') => Scm.read_list(r)
			Ok(')') => Err({ pos: Scm.here(r), message: "unexpected closing parenthesis" })
			Ok('"') => Scm.read_string(r)
			Ok(_) => Scm.read_atom(r)
		}
	}

	## A list keeps the position of its opening parenthesis.
	read_list : R -> Try((Sx, R), Problem)
	read_list = |r0| {
		start = Scm.here(r0)
		var $r = Scm.skip_trivia(Scm.advance(r0))
		var $items = []
		while Scm.peek($r) != Ok(')') {
			if $r.at >= $r.bytes.len() {
				return Err({ pos: start, message: "unterminated list" })
			}
			(item, next) = Scm.read_expr($r)?
			$items = $items.append(item)
			$r = Scm.skip_trivia(next)
		}
		Ok((List($items, start), Scm.advance($r)))
	}

	## The escapes `\n`, `\r`, `\t`, `\"` and `\\`; no literal line break.
	read_string : R -> Try((Sx, R), Problem)
	read_string = |r0| {
		start = Scm.here(r0)
		var $r = Scm.advance(r0)
		var $out = []
		while $r.at < $r.bytes.len() {
			b = Scm.peek($r) ?? 0
			if b == '"' {
				s = Str.from_utf8($out) ? |_| { pos: start, message: "string is not valid UTF-8" }
				return Ok((Str(s, start), Scm.advance($r)))
			} else if b == '\n' or b == '\r' {
				return Err({ pos: start, message: "strings cannot contain literal newlines" })
			} else if b == '\\' {
				esc_at = Scm.here($r)
				$r = Scm.advance($r)
				e = Scm.peek($r) ? |_| { pos: start, message: "unterminated string escape" }
				decoded = match e {
					'n' => '\n'
					'r' => '\r'
					't' => '\t'
					'"' => '"'
					'\\' => '\\'
					_ => return Err({ pos: esc_at, message: "unsupported string escape" })
				}
				$out = $out.append(decoded)
				$r = Scm.advance($r)
			} else {
				$out = $out.append(b)
				$r = Scm.advance($r)
			}
		}
		Err({ pos: start, message: "unterminated string" })
	}

	is_delimiter : U8 -> Bool
	is_delimiter = |b| b == ' ' or b == '\t' or b == '\r' or b == '\n' or b == '(' or b == ')' or b == '"' or b == ';'

	## `true`, `false`, an I64, a decimal (digits with one `.`), else a word.
	read_atom : R -> Try((Sx, R), Problem)
	read_atom = |r0| {
		start = Scm.here(r0)
		var $r = r0
		while $r.at < $r.bytes.len() and !Scm.is_delimiter(Scm.peek($r) ?? ' ') {
			$r = Scm.advance($r)
		}
		text = Str.from_utf8($r.bytes.sublist({ start: r0.at, len: $r.at - r0.at })) ? |_| { pos: start, message: "atom is not valid UTF-8" }
		Ok((Scm.atom(text, start), $r))
	}

	## The meaning of an atom's text. The line reader (`Emit.read`) uses it too.
	atom : Str, Pos -> Sx
	atom = |text, pos|
		if text == "true" {
			Bool(Bool.True, pos)
		} else if text == "false" {
			Bool(Bool.False, pos)
		} else {
			match I64.from_str(text) {
				Ok(n) => Int(n, pos)
				Err(_) =>
					if Scm.is_decimal(text) {
						match Dec.from_str(text) {
							Ok(d) => Num(d, pos)
							Err(_) => Sym(text, pos)
						}
					} else {
						Sym(text, pos)
					}
			}
		}

	## An optional `-`, digits, one `.`, digits; a digit on each side.
	is_decimal : Str -> Bool
	is_decimal = |text| {
		bytes = text.to_utf8()
		body = if (bytes.first() == Ok('-')) bytes.drop_first(1) else bytes
		parts = body.split_on('.')
		match parts {
			[whole, frac] => !whole.is_empty() and !frac.is_empty() and whole.all(Scm.is_digit) and frac.all(Scm.is_digit)
			_ => Bool.False
		}
	}

	is_digit : U8 -> Bool
	is_digit = |b| b >= '0' and b <= '9'

	# ------------------------------------------------------------ s-expr views

	pos_of : Sx -> Pos
	pos_of = |sx|
		match sx {
			Sym(_, p) => p
			Str(_, p) => p
			Int(_, p) => p
			Num(_, p) => p
			Bool(_, p) => p
			List(_, p) => p
		}

	## An exact bare word; a quoted string is never a keyword.
	is_sym : Sx, Str -> Bool
	is_sym = |sx, want|
		match sx {
			Sym(s, _) => s == want
			_ => Bool.False
		}

	## How a form is spelled in a message.
	show : Sx -> Str
	show = |sx|
		match sx {
			Sym(s, _) => s
			Str(s, _) => "\"${s}\""
			Int(n, _) => n.to_str()
			Num(d, _) => d.to_str()
			Bool(b, _) => if (b) "true" else "false"
			List(xs, _) => "(${Str.join_with(xs.map(Scm.show), " ")})"
		}

	## A message at the expression that broke the rule.
	bad : Sx, Str -> Problem
	bad = |sx, message| { pos: Scm.pos_of(sx), message }

	string : Sx, Str -> Try(Str, Problem)
	string = |sx, what|
		match sx {
			Str(s, _) => Ok(s)
			_ => Err(Scm.bad(sx, "${what} must be a string, got ${Scm.show(sx)}"))
		}

	symbol : Sx, Str -> Try(Str, Problem)
	symbol = |sx, what|
		match sx {
			Sym(s, _) => Ok(s)
			_ => Err(Scm.bad(sx, "${what} must be a bare word, got ${Scm.show(sx)}"))
		}

	unsigned : Sx, Str -> Try(U64, Problem)
	unsigned = |sx, what|
		match sx {
			Int(n, _) if n >= 0 => Ok(n.to_u64_wrap())
			_ => Err(Scm.bad(sx, "${what} must be a non-negative integer, got ${Scm.show(sx)}"))
		}

	integer : Sx, Str -> Try(I64, Problem)
	integer = |sx, what|
		match sx {
			Int(n, _) => Ok(n)
			_ => Err(Scm.bad(sx, "${what} must be an integer, got ${Scm.show(sx)}"))
		}

	## An integer or a decimal, as a `Dec`.
	decimal : Sx, Str -> Try(Dec, Problem)
	decimal = |sx, what|
		match sx {
			Int(n, _) => Ok(n.to_dec())
			Num(d, _) => Ok(d)
			_ => Err(Scm.bad(sx, "${what} must be a number, got ${Scm.show(sx)}"))
		}

	boolean : Sx, Str -> Try(Bool, Problem)
	boolean = |sx, what|
		match sx {
			Bool(b, _) => Ok(b)
			_ => Err(Scm.bad(sx, "${what} must be true or false, got ${Scm.show(sx)}"))
		}

	## The arguments of a form, checked to be exactly `n` long.
	arity : Sx, List(Sx), U64 -> Try(List(Sx), Problem)
	arity = |form, args, n|
		if args.len() == n {
			Ok(args)
		} else {
			Err(Scm.bad(form, "${Scm.head_of(form)} takes ${n.to_str()} argument(s), got ${args.len().to_str()}"))
		}

	head_of : Sx -> Str
	head_of = |form|
		match form {
			List([Sym(h, _), ..], _) => h
			_ => Scm.show(form)
		}

	## An argument at a position an arity check established.
	arg : List(Sx), U64 -> Sx
	arg = |args, i|
		match args.get(i) {
			Ok(sx) => sx
			Err(_) => crash "Scm.arg: an index past the arity check"
		}

	## `:key value` pairs, each key at most once.
	keywords : Sx, List(Sx) -> Try(List({ key : Str, value : Sx }), Problem)
	keywords = |form, items| {
		if items.len() % 2 != 0 {
			return Err(Scm.bad(form, "keyword arguments come in :key value pairs"))
		}
		var $out = []
		var $i = 0.U64
		while $i < items.len() {
			k = Scm.arg(items, $i)
			key = Scm.symbol(k, "a keyword")?
			if !key.starts_with(":") {
				return Err(Scm.bad(k, "expected a :keyword, got ${key}"))
			}
			if $out.any(|f| f.key == key) {
				return Err(Scm.bad(k, "${key} is given twice"))
			}
			$out = $out.append({ key, value: Scm.arg(items, $i + 1) })
			$i = $i + 2
		}
		Ok($out)
	}

	## The value of a required keyword.
	required : Sx, List({ key : Str, value : Sx }), Str -> Try(Sx, Problem)
	required = |form, fields, key|
		match fields.find_first(|f| f.key == key) {
			Ok(f) => Ok(f.value)
			Err(_) => Err(Scm.bad(form, "${Scm.head_of(form)} needs ${key}"))
		}
}

expect Scm.read_one("(a \"b\" 3 -4 0.5 true)") == Ok(List([Sym("a", { line: 1, column: 2 }), Str("b", { line: 1, column: 4 }), Int(3, { line: 1, column: 8 }), Int(-4, { line: 1, column: 10 }), Num(0.5, { line: 1, column: 13 }), Bool(Bool.True, { line: 1, column: 17 })], { line: 1, column: 1 }))
expect Scm.read_one("; c\n  (x)").map_ok(Scm.pos_of) == Ok({ line: 2, column: 3 })
expect Scm.read_one("\"a\\n\\\"b\"") == Ok(Str("a\n\"b", { line: 1, column: 1 }))
expect Scm.read_one("(a") == Err({ pos: { line: 1, column: 1 }, message: "unterminated list" })
expect Scm.read_one("(a))") == Err({ pos: { line: 1, column: 4 }, message: "expected exactly one top-level s-expression" })
expect Scm.read_one("") == Err({ pos: { line: 1, column: 1 }, message: "expected one s-expression" })
expect Scm.read_one("\"a\\q\"") == Err({ pos: { line: 1, column: 3 }, message: "unsupported string escape" })
expect Scm.read_one("#inc") == Ok(Sym("#inc", { line: 1, column: 1 }))
expect Scm.read_one("1.") == Ok(Sym("1.", { line: 1, column: 1 }))
expect Scm.describe({ pos: { line: 3, column: 7 }, message: "m" }) == "3:7: m"
