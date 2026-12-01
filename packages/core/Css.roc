## One declaration of a `style` attribute, read with the token rules of CSS Syntax 3
## (Tokenization): `View.keeps_style`. hostlib/engine/style.zig is the same rule, with the same
## functions, and hostlib/test/styles.txt holds both to one table.
Css :: [].{

	## Whether `name: value` is one declaration (`View.keeps_style` says what is not).
	keeps : Str, Str -> Bool
	keeps = |name, value| {
		n = name.to_utf8()
		!n.is_empty() and n.all(is_word) and check(value.to_utf8()) == Ok({})
	}
}

# The brackets that can be open at the same time.
depth : U64
depth = 32

check : List(U8) -> Try({}, [Refused])
check = |v| {
	var $close = []
	var $i = 0
	while $i < v.len() {
		c = at(v, $i)
		if is_word(c) or c == '\\' {
			start = $i
			end = word_end(v, start)?
			$i = end
			if at(v, end) == '(' {
				# `(` right after a number, `#hash` or `@word` is in no valid CSS.
				if !is_function(v, start) {
					return Err(Refused)
				}
				# Text right after `url(` is one token; the next round opens the one of a string.
				match before_url(v, start, end) {
					Ok(before) => {
						# Some readers end a word early (at a character that is no ASCII, after the range
						# of `u+a`) and read `url(` after it, so no function has a name that ends in `url`.
						if before > 0 {
							return Err(Refused)
						}
						k = skip_space(v, end + 1)
						if at(v, k) != '"' and at(v, k) != '\'' {
							$i = url_end(v, k)?
						}
					}
					Err(NoUrl) => {}
				}
			}
		} else if c == '"' or c == '\'' {
			$i = string_end(v, $i)?
		} else if c == '/' and at(v, $i + 1) == '*' {
			$i = comment_end(v, $i + 2)?
		} else {
			if c == '(' or c == '[' or c == '{' {
				if $close.len() == depth or (c == '{' and $close.is_empty()) {
					return Err(Refused)
				}
				$close = $close.append(if (c == '(') ')' else c + 2)
			} else if c == ')' or c == ']' or c == '}' {
				if $close.last() != Ok(c) {
					return Err(Refused)
				}
				$close = $close.drop_last(1)
			} else if c == '!' or c == 0 or (c == ';' and $close.is_empty()) {
				return Err(Refused)
			}
			$i = $i + 1
		}
	}
	if ($close.is_empty()) Ok({}) else Err(Refused)
}

# A character of an identifier, or of a number.
is_word : U8 -> Bool
is_word = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or is_digit(c) or c == '-' or c == '_' or c >= 0x80

is_digit : U8 -> Bool
is_digit = |c| c >= '0' and c <= '9'

is_space : U8 -> Bool
is_space = |c| c == ' ' or c == '\t' or is_newline(c)

is_newline : U8 -> Bool
is_newline = |c| c == '\n' or c == '\r' or c == 0x0C

# The byte at `i`, 0 past the end.
at : List(U8), U64 -> U8
at = |v, i| v.get(i) ?? 0

skip_space : List(U8), U64 -> U64
skip_space = |v, from| {
	var $i = from
	while is_space(at(v, $i)) {
		$i = $i + 1
	}
	$i
}

# The place after the word at `start`.
word_end : List(U8), U64 -> Try(U64, [Refused])
word_end = |v, start| {
	var $i = start
	while is_word(at(v, $i)) or at(v, $i) == '\\' {
		$i = char_at(v, $i)?.end
	}
	Ok($i)
}

# The character of a word at `i`, an escape decoded. An error: the `\` escapes nothing.
char_at : List(U8), U64 -> Try({ char : U32, end : U64 }, [Refused])
char_at = |v, i| {
	c = at(v, i + 1)
	if at(v, i) != '\\' {
		Ok({ char: at(v, i).to_u32(), end: i + 1 })
	} else if c == 0 or is_newline(c) {
		Err(Refused)
	} else {
		var $char = 0.U32
		var $k = i + 1
		while $k < i + 7 and hex(at(v, $k)) < 16 {
			$char = $char * 16 + hex(at(v, $k)).to_u32()
			$k = $k + 1
		}
		if $k == i + 1 {
			Ok({ char: c.to_u32(), end: i + 2 })
		} else {
			# One whitespace ends a hex escape; CR LF is one.
			k = if (at(v, $k) == '\r' and at(v, $k + 1) == '\n') $k + 1 else $k
			Ok({ char: $char, end: if (is_space(at(v, k))) k + 1 else k })
		}
	}
}

# The value of a hex digit, 16 for no digit.
hex : U8 -> U8
hex = |c| if (is_digit(c)) c - '0' else if (c >= 'a' and c <= 'f') c - 'a' + 10 else if (c >= 'A' and c <= 'F') c - 'A' + 10 else 16

# Whether the word at `start`, with a `(` after it, names a function.
is_function : List(U8), U64 -> Bool
is_function = |v, start| {
	before = if (start > 0) at(v, start - 1) else 0
	c = at(v, if (at(v, start) == '-') start + 1 else start)
	before != '#' and before != '@' and (is_word(c) or c == '\\') and !is_digit(c)
}

# The count of what is before the `url` at the end of the word from `start` to `end`, in any case
# and with any escapes. An error: the word ends in something else.
before_url : List(U8), U64, U64 -> Try(U64, [NoUrl])
before_url = |v, start, end| {
	var $i = start
	var $n = 0.U64
	var $match = 0.U8
	while $i < end {
		match char_at(v, $i) {
			Ok(c) => {
				char = c.char.bitwise_or(0x20)
				$match = if (char == 'u') 1 else if ((char == 'r' and $match == 1) or (char == 'l' and $match == 2)) $match + 1 else 0
				$n = $n + 1
				$i = c.end
			}
			Err(Refused) => {
				return Err(NoUrl)
			}
		}
	}
	if ($match == 3) Ok($n - 3) else Err(NoUrl)
}

# The place after the `)` of a `url(` whose text starts at `from`.
url_end : List(U8), U64 -> Try(U64, [Refused])
url_end = |v, from| {
	var $i = from
	while $i < v.len() {
		c = at(v, $i)
		if c == ')' {
			return Ok($i + 1)
		} else if is_space(c) {
			k = skip_space(v, $i)
			return if (at(v, k) == ')') Ok(k + 1) else Err(Refused)
		} else if c < ' ' or c == 0x7F or c == '"' or c == '\'' or c == '(' {
			return Err(Refused)
		} else if c == '\\' {
			n = at(v, $i + 1)
			if n == 0 or is_newline(n) {
				return Err(Refused)
			}
			$i = $i + 2
		} else {
			$i = $i + 1
		}
	}
	Err(Refused)
}

# The place after the end of the string at `start`.
string_end : List(U8), U64 -> Try(U64, [Refused])
string_end = |v, start| {
	var $i = start + 1
	while $i < v.len() {
		c = at(v, $i)
		if c == at(v, start) {
			return Ok($i + 1)
		} else if is_newline(c) {
			return Err(Refused)
		}
		# An escaped newline goes on; the LF of an escaped CR LF is refused as one of its own.
		$i = if (c == '\\') $i + 2 else $i + 1
	}
	Err(Refused)
}

# The place after the end of the comment whose text starts at `from`.
comment_end : List(U8), U64 -> Try(U64, [Refused])
comment_end = |v, from| {
	var $i = from
	while $i < v.len() {
		if at(v, $i) == '*' and at(v, $i + 1) == '/' {
			return Ok($i + 2)
		}
		$i = $i + 1
	}
	Err(Refused)
}

expect Css.keeps("color", "red") and Css.keeps("--c", "") and !Css.keeps("color", "red; x: y") and !Css.keeps("", "red")
