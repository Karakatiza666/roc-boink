## GFM extended autolinks (GFM 0.29 "Autolinks (extension)"): the places in a text where a bare
## `www.` address, an `http://`, `https://` or `ftp://` URL, or an email address starts a link.
## `Tree` uses it for the `Text` of a paragraph, never for code, HTML, link content or alt text.
## Every cut is at an ASCII byte, so the parts of a text stay valid UTF-8.

Autolink :: [].{

	## The links of a text, in order: the byte range `s` to `e` and the destination. They do not overlap.
	scan : List(U8) -> List({ s : U64, e : U64, dest : Str })
	scan = |b| {
		n = b.len()
		var $i = 0
		var $floor = 0
		var $out = []
		while $i < n {
			found =
				if byte(b, $i) == '@' {
					email(b, $floor, $i)
				} else if starts_here(b, $i) {
					url(b, $i)
				} else {
					Err({})
				}
			match found {
				Ok(l) => {
					$out = $out.append(l)
					$i = l.e
					$floor = l.e
				}
				Err(_) => {
					$i = $i + 1
				}
			}
		}
		$out
	}
}

# The longest domain that a link may have (a real domain has at most 253 bytes).
max_domain : U64
max_domain = 255

byte : List(U8), U64 -> U8
byte = |b, i| b.get(i) ?? 0

is_space : U8 -> Bool
is_space = |c| c == ' ' or c == '\t' or c == '\n' or c == '\r'

is_alnum : U8 -> Bool
is_alnum = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9')

# A byte of a URL domain: a letter, a digit, `_`, `-` or a byte of a non-ASCII character.
is_dom : U8 -> Bool
is_dom = |c| is_alnum(c) or c == '_' or c == '-' or c >= 128

# A byte of the local part of an email.
is_local : U8 -> Bool
is_local = |c| is_alnum(c) or c == '.' or c == '+' or c == '_' or c == '-'

# AL2: a link starts at the start of the text, or after white space, `*`, `_`, `~` or `(`.
starts_here : List(U8), U64 -> Bool
starts_here = |b, i| {
	if i == 0 {
		Bool.True
	} else {
		p = byte(b, i - 1)
		is_space(p) or p == '*' or p == '_' or p == '~' or p == '('
	}
}

lower : U8 -> U8
lower = |c| if (c >= 'A' and c <= 'Z') c + 32 else c

# Does `b` hold `word` at `i`? `fold_case`: ASCII case is ignored.
at_word : List(U8), U64, Str, Bool -> Bool
at_word = |b, i, word, fold_case| {
	w = word.to_utf8()
	w.fold_with_index(
		Bool.True,
		|ok, c, k| {
			x = byte(b, i + k)
			ok and (if (fold_case) lower(x) == c else x == c)
		},
	)
}

# AL3: the segments of a domain (bytes `s` to `e`) are not empty, there are two or more, and the
# last two have no `_`.
domain_ok : List(U8), U64, U64 -> Bool
domain_ok = |b, s, e| {
	var $dots = []
	var $empty = byte(b, s) == '.'
	var $k = s
	while $k < e {
		if byte(b, $k) == '.' {
			if byte(b, $k + 1) == '.' {
				$empty = Bool.True
			}
			$dots = $dots.append($k)
		}
		$k = $k + 1
	}
	d = $dots.len()
	if $empty or d == 0 {
		Bool.False
	} else {
		from = if (d >= 2) ($dots.get(d - 2) ?? s) + 1 else s
		!b.sublist({ start: from, len: e - from }).contains('_')
	}
}

text_of : List(U8), U64, U64 -> Str
text_of = |b, s, e| Str.from_utf8_lossy(b.sublist({ start: s, len: e - s }))

# AL3 to AL5, AL7: a URL that starts at `i`.
url : List(U8), U64 -> Try({ s : U64, e : U64, dest : Str }, {})
url = |b, i| {
	n = b.len()
	scheme =
		if at_word(b, i, "www.", Bool.False) {
			Ok((i, "http://"))
		} else if at_word(b, i, "http://", Bool.True) {
			Ok((i + 7, ""))
		} else if at_word(b, i, "https://", Bool.True) {
			Ok((i + 8, ""))
		} else if at_word(b, i, "ftp://", Bool.True) {
			Ok((i + 6, ""))
		} else {
			Err({})
		}
	match scheme {
		Err(_) => Err({})
		Ok((ds, prefix)) => {
			var $j = ds
			while $j < n and $j - ds <= max_domain and (is_dom(byte(b, $j)) or byte(b, $j) == '.') {
				$j = $j + 1
			}
			var $de = $j
			while $de > ds and byte(b, $de - 1) == '.' {
				$de = $de - 1
			}
			if $j - ds > max_domain or !domain_ok(b, ds, $de) {
				Err({})
			} else {
				de = $de
				var $e = $j
				while $e < n and !is_space(byte(b, $e)) and byte(b, $e) != '<' {
					$e = $e + 1
				}
				e = trim(b, de, i, $e)
				Ok({ s: i, e, dest: "${prefix}${text_of(b, i, e)}" })
			}
		}
	}
}

# AL5: the end of a link that starts at `s`, from `e0`, without trailing punctuation. It never goes below `de`.
trim : List(U8), U64, U64, U64 -> U64
trim = |b, de, s, e0| {
	var $opens = b.sublist({ start: s, len: e0 - s }).count_if(|c| c == '(')
	var $closes = b.sublist({ start: s, len: e0 - s }).count_if(|c| c == ')')
	var $e = e0
	while $e > de {
		c = byte(b, $e - 1)
		if c == '?' or c == '!' or c == '.' or c == ',' or c == ':' or c == '*' or c == '_' or c == '~' {
			$e = $e - 1
		} else if c == ')' and $closes > $opens {
			$closes = $closes - 1
			$e = $e - 1
		} else if c == ';' {
			var $p = $e - 1
			while $p > de and is_alnum(byte(b, $p - 1)) {
				$p = $p - 1
			}
			if $p < $e - 1 and $p > de and byte(b, $p - 1) == '&' {
				$e = $p - 1
			} else {
				break
			}
		} else {
			break
		}
	}
	$e
}

# AL6: an email whose `@` is at `at`; the local part starts at `floor` or later.
email : List(U8), U64, U64 -> Try({ s : U64, e : U64, dest : Str }, {})
email = |b, floor, at| {
	n = b.len()
	var $s = at
	while $s > floor and is_local(byte(b, $s - 1)) {
		$s = $s - 1
	}
	var $j = at + 1
	while $j < n and (is_alnum(byte(b, $j)) or byte(b, $j) == '-' or byte(b, $j) == '_' or byte(b, $j) == '.') {
		$j = $j + 1
	}
	var $e = $j
	while $e > at + 1 and byte(b, $e - 1) == '.' {
		$e = $e - 1
	}
	last = byte(b, $e - 1)
	if $s == at or $e <= at + 1 or last == '-' or last == '_' or !email_domain_ok(b, at + 1, $e) {
		Err({})
	} else {
		Ok({ s: $s, e: $e, dest: "mailto:${text_of(b, $s, $e)}" })
	}
}

# AL6: at least one `.`, and no empty segment.
email_domain_ok : List(U8), U64, U64 -> Bool
email_domain_ok = |b, s, e| {
	var $dots = 0
	var $empty = byte(b, s) == '.'
	var $k = s
	while $k < e {
		if byte(b, $k) == '.' {
			$dots = $dots + 1
			if byte(b, $k + 1) == '.' {
				$empty = Bool.True
			}
		}
		$k = $k + 1
	}
	$dots > 0 and !$empty
}
