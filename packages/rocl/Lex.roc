## The words of Roc, line by line: enough to find brackets, texts and comments, not to parse
## expressions. The reader of `.rocl` files uses it, and an editor can color a line with it.
Lex :: [].{

	## `Word` starts with a small letter or `_` and can be a keyword. `Upper` is a tag, a type or a
	## module. `Var` is `$name`. `Text` is a piece of a string: `"a${b}c"` has the pieces `"a` and
	## `c"`, and between them the brackets `${` and `}`. `Ref` is `&name.name`.
	Kind : [Word, Upper, Var, Number, Text, Char, Comment, Open, Close, Op, Ref]

	## `at` is a byte offset. `depth` is the number of open brackets around the token. A bracket
	## counts as outside of itself.
	Token : { kind : Kind, at : U64, len : U64, depth : U64 }

	## An open bracket. For the `${` of a string, `mark` is `"`, or `\` in a string of `\\` lines.
	Open : { mark : U8, at : U64 }

	## An error at a place, with a sentence for the author.
	Fault : { at : U64, len : U64, title : Str, text : Str }

	## A line. A comment is its last token. `end` is the end of the text without the line ending,
	## `next` is the start of the next line. `open` are the brackets that stay open.
	Line : { tokens : List(Token), open : List(Open), faults : List(Fault), end : U64, next : U64 }

	## The line of `src` that starts at `start`. `before` are the open brackets of the line above.
	line : List(U8), U64, List(Open) -> Line
	line = |src, start, before| {
		{ end, next } = line_end(src, start)
		var $tokens = List.with_capacity(16)
		var $open = before
		var $faults = []
		var $i = start
		while $i < end {
			b = byte(src, $i)
			depth = $open.len()
			if b == ' ' or b == '\t' or b == '\r' {
				$i = $i + 1
			} else if b == '"' or (b == '\\' and byte(src, $i + 1) == '\\') {
				mark = b
				stop = string_end(src, if (b == '"') $i + 1 else $i + 2, end, mark)
				(tokens, open, faults) = string_piece($tokens, $open, $faults, $i, stop, mark)
				$tokens = tokens
				$open = open
				$faults = faults
				$i = stop.next
			} else if b == ')' or b == ']' or b == '}' {
				closed = close($open, b, $i)
				$open = closed.open
				$faults = $faults.concat(closed.faults)
				$tokens = $tokens.append({ kind: Close, at: $i, len: 1, depth: $open.len() })
				$i = $i + 1
				match closed.resume {
					Code => {}
					Text(mark) => {
						stop = string_end(src, $i, end, mark)
						(tokens, open, faults) = string_piece($tokens, $open, $faults, $i, stop, mark)
						$tokens = tokens
						$open = open
						$faults = faults
						$i = stop.next
					}
				}
			} else if b == '(' or b == '[' or b == '{' {
				$tokens = $tokens.append({ kind: Open, at: $i, len: 1, depth })
				$open = $open.append({ mark: b, at: $i })
				$i = $i + 1
			} else if b == '\'' {
				stop = char_end(src, $i, end)
				if !stop.closed {
					$faults = $faults.append({ at: $i, len: 1, title: "UNCLOSED CHARACTER", text: "This `'` starts a character, and no `'` ends it." })
				}
				$tokens = $tokens.append({ kind: Char, at: $i, len: stop.at - $i, depth })
				$i = stop.at
			} else {
				(kind, len) = plain(src, $i, end)
				if b == '&' and kind != Ref {
					$faults = $faults.append({ at: $i, len, title: "NAME EXPECTED", text: "An `&` stands before the name of an item or of a field of the state, as in `&lamp`. The Roc word for \"and\" is `and`." })
				}
				$tokens = $tokens.append({ kind, at: $i, len, depth })
				$i = $i + len
			}
		}
		{ tokens: $tokens, open: $open, faults: $faults, end, next }
	}

	## Whether a `Word` is a keyword of Roc or of `.rocl`.
	is_keyword : Str -> Bool
	is_keyword = |word|
		match word {
			"and" | "as" | "break" | "crash" | "dbg" | "else" | "expect" | "exposing" | "for" | "if" | "import" | "in" | "let" | "match" | "or" | "return" | "state" | "var" | "where" | "while" => True
			_ => False
		}

	## Whether a line that starts at `i` with this character goes on with the expression of the
	## line above. No expression starts like this.
	continues : List(U8), U64 -> Bool
	continues = |src, i| {
		after = byte(src, i + 1)
		match byte(src, i) {
			'.' => is_small(after) or is_digit(after) or (after == '.' and (byte(src, i + 2) == '<' or byte(src, i + 2) == '='))
			'+' | '*' | '/' | '%' | '<' | '>' | '?' => True
			'=' | '!' => after == '='
			'|' | '-' => after == '>'
			'a' => after == 'n' and byte(src, i + 2) == 'd' and !is_word(byte(src, i + 3))
			'o' => after == 'r' and !is_word(byte(src, i + 2))
			_ => False
		}
	}

	## The bytes of a token.
	bytes : List(U8), Token -> List(U8)
	bytes = |src, token| src.sublist({ start: token.at, len: token.len })

	## The end of the line without LF or CR LF, and the start of the next line.
	line_end : List(U8), U64 -> { end : U64, next : U64 }
	line_end = |src, start| {
		var $i = start
		size = src.len()
		while $i < size and byte(src, $i) != '\n' {
			$i = $i + 1
		}
		end = if ($i > start and byte(src, $i - 1) == '\r') $i - 1 else $i
		{ end, next: if ($i < size) $i + 1 else $i }
	}
}

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

## Where a piece of a string ends. `next` is where the reader goes on, after the `${` of a hole.
Stop : { at : U64, next : U64, why : [Closed, Hole, LineEnd] }

string_end : List(U8), U64, U64, U8 -> Stop
string_end = |src, from, end, mark| {
	var $i = from
	var $stop = { at: end, next: end, why: LineEnd }
	var $looking = True
	while $looking and $i < end {
		b = byte(src, $i)
		if b == '\\' {
			$i = $i + 2
		} else if b == '"' and mark == '"' {
			$stop = { at: $i + 1, next: $i + 1, why: Closed }
			$looking = False
		} else if b == '$' and byte(src, $i + 1) == '{' {
			$stop = { at: $i, next: $i + 2, why: Hole }
			$looking = False
		} else {
			$i = $i + 1
		}
	}
	if $looking and mark == '"' {
		# With no closing quote, the brackets and commas at the end of the line count as code. So
		# `Text.new("abc)` has one error and not two.
		at = before_closers(src, from, end)
		{ at, next: at, why: LineEnd }
	} else {
		$stop
	}
}

before_closers : List(U8), U64, U64 -> U64
before_closers = |src, from, end| {
	var $i = end
	while $i > from and is_closer(byte(src, $i - 1)) {
		$i = $i - 1
	}
	$i
}

is_closer : U8 -> Bool
is_closer = |b| b == ')' or b == ']' or b == '}' or b == ',' or b == ' ' or b == '\t' or b == '\r'

string_piece : List(Lex.Token), List(Lex.Open), List(Lex.Fault), U64, Stop, U8 -> (List(Lex.Token), List(Lex.Open), List(Lex.Fault))
string_piece = |tokens, open, faults, at, stop, mark| {
	depth = open.len()
	text = tokens.append({ kind: Text, at, len: stop.at - at, depth })
	match stop.why {
		Closed => (text, open, faults)
		Hole => (text.append({ kind: Open, at: stop.at, len: 2, depth }), open.append({ mark, at: stop.at }), faults)
		LineEnd =>
			if mark == '"' {
				(text, open, faults.append({ at, len: 1, title: "UNCLOSED TEXT", text: "This text has no `\"` at its end. A text ends on its line. For several lines, start each line with `\\\\`." }))
			} else {
				(text, open, faults)
			}
	}
}

## The end of the character literal at `at`.
char_end : List(U8), U64, U64 -> { at : U64, closed : Bool }
char_end = |src, at, end| {
	var $i = at + 1
	while $i < end and byte(src, $i) != '\'' {
		$i = if (byte(src, $i) == '\\') $i + 2 else $i + 1
	}
	if $i < end {
		{ at: $i + 1, closed: True }
	} else {
		stop = before_closers(src, at + 1, end)
		{ at: stop, closed: False }
	}
}

## Closes the innermost bracket that fits. The brackets inside of it that are still open are errors.
close : List(Lex.Open), U8, U64 -> { open : List(Lex.Open), faults : List(Lex.Fault), resume : [Code, Text(U8)] }
close = |open, b, at| {
	var $n = open.len()
	while $n > 0 and !is_pair((open.get($n - 1) ?? { mark: 0, at: 0 }).mark, b) {
		$n = $n - 1
	}
	if $n == 0 {
		text = "Nothing is open here, so this `${char(b)}` closes nothing. Remove it, or add the bracket that it closes."
		{ open, faults: [{ at, len: 1, title: "BRACKET WITHOUT PARTNER", text }], resume: Code }
	} else {
		mark = (open.get($n - 1) ?? { mark: 0, at: 0 }).mark
		inner = open.drop_first($n)
		faults = inner.map(|o| { at: o.at, len: open_len(o.mark), title: "UNCLOSED BRACKET", text: "This `${open_text(o.mark)}` is still open where a `${char(b)}` closes a bracket around it." })
		{ open: open.take_first($n - 1), faults, resume: if (mark == '"' or mark == '\\') Text(mark) else Code }
	}
}

is_pair : U8, U8 -> Bool
is_pair = |mark, b|
	match b {
		')' => mark == '('
		']' => mark == '['
		_ => mark == '{' or mark == '"' or mark == '\\'
	}

open_len : U8 -> U64
open_len = |mark| if (mark == '"' or mark == '\\') 2 else 1

open_text : U8 -> Str
open_text = |mark| if (mark == '"' or mark == '\\') "\${" else char(mark)

char : U8 -> Str
char = |b| Str.from_utf8_lossy([b])

is_small : U8 -> Bool
is_small = |b| (b >= 'a' and b <= 'z') or b == '_'

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

is_word : U8 -> Bool
is_word = |b| is_small(b) or is_digit(b) or (b >= 'A' and b <= 'Z')

word_end : List(U8), U64 -> U64
word_end = |src, from| {
	var $i = from
	while is_word(byte(src, $i)) {
		$i = $i + 1
	}
	$i
}

## The kind and the length of a token that is no string, character or bracket.
plain : List(U8), U64, U64 -> (Lex.Kind, U64)
plain = |src, i, end| {
	b = byte(src, i)
	after = byte(src, i + 1)
	if b == '#' {
		(Comment, end - i)
	} else if is_digit(b) {
		(Number, number_end(src, i) - i)
	} else if is_word(b) {
		stop = word_end(src, i)
		# `go!` is a name, and `a!=b` is a comparison.
		bang = byte(src, stop) == '!' and byte(src, stop + 1) != '='
		(if (is_small(b)) Word else Upper, (if (bang) stop + 1 else stop) - i)
	} else if b == '$' and is_small(after) {
		(Var, word_end(src, i + 1) - i)
	} else if b == '&' and is_small(after) {
		(Ref, path_end(src, i + 1) - i)
	} else {
		(Op, op_len(src, i))
	}
}

number_end : List(U8), U64 -> U64
number_end = |src, from| {
	stop = word_end(src, from)
	fraction = if (byte(src, stop) == '.' and is_digit(byte(src, stop + 1))) word_end(src, stop + 1) else stop
	last = byte(src, fraction - 1)
	sign = byte(src, fraction)
	is_hex = byte(src, from) == '0' and byte(src, from + 1) == 'x'
	if (last == 'e' or last == 'E') and (sign == '-' or sign == '+') and is_digit(byte(src, fraction + 1)) and !is_hex {
		word_end(src, fraction + 1)
	} else {
		fraction
	}
}

## The end of `home.lamp`. A name before `(` is a method and not a part of the path, so
## `&post.nth(2)` is the path `post`.
path_end : List(U8), U64 -> U64
path_end = |src, from| {
	var $end = word_end(src, from)
	var $looking = True
	while $looking {
		if byte(src, $end) == '.' and is_small(byte(src, $end + 1)) {
			stop = word_end(src, $end + 1)
			if byte(src, stop) == '(' {
				$looking = False
			} else {
				$end = stop
			}
		} else {
			$looking = False
		}
	}
	$end
}

op_len : List(U8), U64 -> U64
op_len = |src, i| {
	b = byte(src, i)
	after = byte(src, i + 1)
	third = byte(src, i + 2)
	match b {
		'.' => if (after == '.') (if (third == '<' or third == '=') 3 else 2) else 1
		'=' => if (after == '=' or after == '>') 2 else 1
		'!' | '<' | '>' => if (after == '=') 2 else 1
		'|' => if (after == '>' or after == '|') 2 else 1
		'-' => if (after == '>') 2 else 1
		':' => if (after == '=' or after == ':') 2 else 1
		'?' | '/' | '&' => if (after == b) 2 else 1
		_ => {
			# All bytes of a character outside of ASCII.
			var $end = i + 1
			while is_inner(byte(src, $end)) {
				$end = $end + 1
			}
			$end - i
		}
	}
}

is_inner : U8 -> Bool
is_inner = |b| b >= 0x80 and b < 0xC0

kinds : Str -> List((Lex.Kind, U64))
kinds = |text| Lex.line(text.to_utf8(), 0, []).tokens.map(|t| (t.kind, t.len))

faults_of : Str -> List((U64, Str))
faults_of = |text| Lex.line(text.to_utf8(), 0, []).faults.map(|f| (f.at, f.title))

expect kinds("lamp = Thing.at(&home.lamp, 0xFF_e-1) # c") == [(Word, 4), (Op, 1), (Upper, 5), (Op, 1), (Word, 2), (Open, 1), (Ref, 10), (Op, 1), (Number, 6), (Op, 1), (Number, 1), (Close, 1), (Comment, 3)]

expect kinds("0.U64..<4 1.5e-3 a!=b go!(\$x) |> ?? ..=") == [(Number, 1), (Op, 1), (Upper, 3), (Op, 3), (Number, 1), (Number, 6), (Word, 1), (Op, 2), (Word, 1), (Word, 3), (Open, 1), (Var, 2), (Close, 1), (Op, 2), (Op, 2), (Op, 3)]

expect kinds("&post.nth(2) &a_1.b.c") == [(Ref, 5), (Op, 1), (Word, 3), (Open, 1), (Number, 1), (Close, 1), (Ref, 8)]

expect kinds("\"a(\${b(\"}\")}]\" c") == [(Text, 3), (Open, 2), (Word, 1), (Open, 1), (Text, 3), (Close, 1), (Close, 1), (Text, 2), (Word, 1)]

expect kinds("['(', '\\'', '\"']") == [(Open, 1), (Char, 3), (Op, 1), (Char, 4), (Op, 1), (Char, 3), (Close, 1)]

expect kinds("\\\\ a ( # \" \${b} [") == [(Text, 11), (Open, 2), (Word, 1), (Close, 1), (Text, 2)]

expect kinds("é €😀") == [(Op, 2), (Op, 3), (Op, 4)]

expect faults_of("f(\"abc)") == [(2, "UNCLOSED TEXT")] and Lex.line("f(\"abc),".to_utf8(), 0, []).open.is_empty()

expect faults_of("f([1, 2)") == [(2, "UNCLOSED BRACKET")] and faults_of("f(1))") == [(4, "BRACKET WITHOUT PARTNER")]

expect faults_of("a & b && 'x") == [(2, "NAME EXPECTED"), (6, "NAME EXPECTED"), (9, "UNCLOSED CHARACTER")]

expect [".at", ".0", "+ 1", "?? 3", "==", "!= 2", "..<4", "|> f", "-> f", "and b", "or", "or(b)"].all(|t| Lex.continues(t.to_utf8(), 0))

expect ["..x", ".Foo", "-1", "|x| x", "!a", "= 3", "=> 3", "android(1)", "order = 2", "or_else", ""].all(|t| !Lex.continues(t.to_utf8(), 0))

# A hole of a string can go over several lines.
expect {
	src = "\"a\${\n\tb\n}c\" d".to_utf8()
	one = Lex.line(src, 0, [])
	two = Lex.line(src, one.next, one.open)
	three = Lex.line(src, two.next, two.open)
	one.faults.is_empty() and two.open.len() == 1 and three.open.is_empty() and three.tokens.map(|t| t.kind) == [Close, Text, Word]
}

expect Lex.line_end("ab\r\ncd".to_utf8(), 0) == { end: 2, next: 4 } and Lex.line_end("ab".to_utf8(), 0) == { end: 2, next: 2 }
