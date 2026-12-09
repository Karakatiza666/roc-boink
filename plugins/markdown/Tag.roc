## HTML tags in markdown (CommonMark 0.31.2, 6.6): an open tag or a closing tag. With holes
## on, boink's forms are tags too: a value `{e}`, holes in a quoted value, and `|` in an
## attribute name (`onclick|prevent`). The plugin copies a tag as it is, so boink checks it.
import Hole

Tag :: [].{

	## The offset after the open or closing tag at `i` (a `<`), before `e`.
	whole : List(U8), U64, U64, Bool -> Try(U64, [No])
	whole = |src, i, e, holes|
		if byte(src, i) != '<' {
			Err(No)
		} else if byte(src, i + 1) == '/' {
			n = name(src, i + 2, e)
			if n == i + 2 {
				Err(No)
			} else {
				q = space(src, n, e)
				if (byte(src, q) == '>' and q < e) Ok(q + 1) else Err(No)
			}
		} else {
			n = name(src, i + 1, e)
			if (n == i + 1) Err(No) else attrs(src, n, e, holes)
		}
}

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

is_alpha : U8 -> Bool
is_alpha = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

is_space : U8 -> Bool
is_space = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r'

## The end of a tag name at `i`: a letter, then letters, digits and `-`.
name : List(U8), U64, U64 -> U64
name = |src, i, e|
	if i < e and is_alpha(byte(src, i)) {
		var $q = i + 1
		while $q < e and (is_alpha(byte(src, $q)) or is_digit(byte(src, $q)) or byte(src, $q) == '-') {
			$q = $q + 1
		}
		$q
	} else {
		i
	}

space : List(U8), U64, U64 -> U64
space = |src, i, e| {
	var $q = i
	while $q < e and is_space(byte(src, $q)) {
		$q = $q + 1
	}
	$q
}

is_attr_start : U8 -> Bool
is_attr_start = |b| is_alpha(b) or b == '_' or b == ':'

is_attr_char : U8, Bool -> Bool
is_attr_char = |b, holes| is_alpha(b) or is_digit(b) or b == '_' or b == '.' or b == ':' or b == '-' or (holes and b == '|')

## The attributes and the end of an open tag, from `i` (after the tag name).
attrs : List(U8), U64, U64, Bool -> Try(U64, [No])
attrs = |src, i, e, holes| {
	var $q = i
	var $result = Err(No)
	var $go = Bool.True
	while $go {
		s = space(src, $q, e)
		b = byte(src, s)
		if s >= e {
			$go = Bool.False
		} else if b == '>' {
			$result = Ok(s + 1)
			$go = Bool.False
		} else if b == '/' and byte(src, s + 1) == '>' and s + 1 < e {
			$result = Ok(s + 2)
			$go = Bool.False
		} else if s > $q and is_attr_start(b) {
			var $n = s + 1
			while $n < e and is_attr_char(byte(src, $n), holes) {
				$n = $n + 1
			}
			v = space(src, $n, e)
			if byte(src, v) == '=' and v < e {
				match value(src, space(src, v + 1, e), e, holes) {
					Ok(end) => {
						$q = end
					}
					Err(_) => {
						$go = Bool.False
					}
				}
			} else {
				$q = $n
			}
		} else {
			$go = Bool.False
		}
	}
	$result
}

## The end of an attribute value at `i`.
value : List(U8), U64, U64, Bool -> Try(U64, [No])
value = |src, i, e, holes| {
	b = byte(src, i)
	if i >= e {
		Err(No)
	} else if b == '"' or b == '\'' {
		var $q = i + 1
		var $bad = Bool.False
		while !$bad and $q < e and byte(src, $q) != b {
			if holes and byte(src, $q) == '{' {
				match Hole.close(src, $q + 1, e) {
					Ok(c) => {
						$q = c + 1
					}
					Err(_) => {
						$bad = Bool.True
					}
				}
			} else {
				$q = $q + 1
			}
		}
		if ($bad or $q >= e) Err(No) else Ok($q + 1)
	} else if holes and b == '{' {
		match Hole.close(src, i + 1, e) {
			Ok(c) => Ok(c + 1)
			Err(_) => Err(No)
		}
	} else {
		var $q = i
		while $q < e and !is_space(byte(src, $q)) and !(['"', '\'', '=', '<', '>', '`'].contains(byte(src, $q))) {
			$q = $q + 1
		}
		if ($q == i) Err(No) else Ok($q)
	}
}

w : Str, Bool -> Try(U64, [No])
w = |s, holes| {
	b = s.to_utf8()
	Tag.whole(b, 0, b.len(), holes)
}

expect w("<a href=\"x\">", Bool.False) == Ok(12)
expect w("<b2 data-x='1' c=d />x", Bool.False) == Ok(21)
expect w("</em >", Bool.False) == Ok(6)
expect w("<a href=\"x\"", Bool.False) == Err(No)
expect w("<33>", Bool.False) == Err(No)
expect w("<a b=\"{c}\">", Bool.False) == Ok(11)
expect w("<button onclick={|_| n = n + 1}>", Bool.True) == Ok(32)
expect w("<button onclick={|_| n = n + 1}>", Bool.False) == Err(No)
expect w("<Counter bind:count={count} />", Bool.True) == Ok(30)
expect w("<a onclick|prevent={f}>", Bool.True) == Ok(23)
