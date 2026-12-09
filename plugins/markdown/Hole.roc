## The scan of a boink hole `{e}`: from the byte after `{` to its `}`, with the brace rule of
## boink's Roc lexer (zig/boink/src/lex.zig, `until` and `string`): `( [ {` open and
## `) ] }` close; a `"` string (with `\` escapes and `${...}` parts), a `'` character and a
## `#` comment to the end of the line hide their brackets. The plugin copies a hole as it
## is, so boink lexes it again and reports its errors at the `.md` file through the map.
Hole :: [].{

	## The offset of the `}` that closes the hole whose body starts at `i`, before `e`.
	close : List(U8), U64, U64 -> Try(U64, [Unclosed])
	close = |src, i, e|
		match until(src, i, e) {
			Ok(p) if byte(src, p) == '}' => Ok(p)
			_ => Err(Unclosed)
		}
}

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

## The offset of the first closer with no opener, from `start`.
until : List(U8), U64, U64 -> Try(U64, [Unclosed])
until = |src, start, e| {
	var $p = start
	var $depth = 0
	while $p < e {
		c = byte(src, $p)
		if c == '#' {
			while $p < e and byte(src, $p) != '\n' {
				$p = $p + 1
			}
		} else if c == '"' {
			$p = string(src, $p, e)?
		} else if c == '\'' {
			var $q = $p + 1
			while $q < e and byte(src, $q) != '\'' {
				if byte(src, $q) == '\\' {
					$q = $q + 1
				}
				$q = $q + 1
			}
			if $q >= e {
				return Err(Unclosed)
			}
			$p = $q + 1
		} else if c == '(' or c == '[' or c == '{' {
			$depth = $depth + 1
			$p = $p + 1
		} else if c == ')' or c == ']' or c == '}' {
			if $depth == 0 {
				return Ok($p)
			}
			$depth = $depth - 1
			$p = $p + 1
		} else {
			$p = $p + 1
		}
	}
	Err(Unclosed)
}

## The offset after the string that starts at `p0` (a `"`).
string : List(U8), U64, U64 -> Try(U64, [Unclosed])
string = |src, p0, e| {
	var $p = p0 + 1
	while $p < e {
		c = byte(src, $p)
		if c == '\\' {
			$p = $p + 2
		} else if c == '"' {
			return Ok($p + 1)
		} else if c == '\n' {
			return Err(Unclosed)
		} else if c == '$' and byte(src, $p + 1) == '{' {
			q = until(src, $p + 2, e)?
			if byte(src, q) != '}' {
				return Err(Unclosed)
			}
			$p = q + 1
		} else {
			$p = $p + 1
		}
	}
	Err(Unclosed)
}

t : Str -> Try(U64, [Unclosed])
t = |s| {
	b = s.to_utf8()
	Hole.close(b, 1, b.len())
}

expect t("{a}") == Ok(2)
expect t("{f({ x: 1 })} x") == Ok(12)
expect t("{\"}\"}") == Ok(4)
expect t("{\"\${a}\"}") == Ok(7)
expect t("{'}'}") == Ok(4)
expect t("{a # }\n}") == Ok(7)
expect t("{a") == Err(Unclosed)
expect t("{a)") == Err(Unclosed)
