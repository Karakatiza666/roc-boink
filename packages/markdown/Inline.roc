## The inline parser of the markdown plugin (CommonMark 0.31.2, part 6): code spans,
## emphasis and strong emphasis (the delimiter run rules of 6.2 and the process of
## appendix A), links and images (inline, full, collapsed and shortcut references),
## autolinks and raw HTML; and link reference definitions (4.7).
##
## The input is a `Piece`: the text of a paragraph or a heading, with the source offset of
## each byte. The output keeps offsets into it, so the renderer copies text in runs.
import Pos exposing [Piece]
import Entity
import Hole
import Tag

Inline :: [].{

	## An inline. `Text(s, e)` and `Raw(s, e)` are bytes of the piece: text is escaped,
	## raw (HTML, a hole) is copied. `Lit(at, bytes)` is the text of a character reference
	## at `at`. `Unclosed(at)` is a `{` with no `}`. Positions are offsets into the piece.
	Inl := [
		Text(U64, U64),
		Raw(U64, U64),
		Lit(U64, List(U8)),
		Unclosed(U64),
		Code(Piece),
		Soft(U64),
		Hard(U64),
		Emph(U64, List(Inl)),
		Strong(U64, List(Inl)),
		Link(U64, Piece, Piece, List(Inl)),
		Image(U64, Piece, Piece, List(Inl)),
		Auto(U64, U64, Bool),
		Delim({ ch : U8, s : U64, e : U64, orig : U64, open : Bool, close : Bool }),
		Bracket({ at : U64, image : Bool, active : Bool }),
	]

	## A link reference definition: its destination and title.
	Def : { dest : Piece, title : Piece }

	Refs : Dict(Str, Def)

	## The inlines of a piece.
	parse : Piece, Refs, Bool -> List(Inl)
	parse = |pc, refs, holes| emphasis(scan(pc, refs, holes))

	## The link reference definitions at the start of a paragraph, and the offset where its
	## text starts after them.
	defs : Piece -> (List((Str, Def)), U64)
	defs = |pc| {
		var $out = []
		var $at = 0
		var $go = Bool.True
		while $go {
			match ref_def(pc, $at) {
				Ok((label, d, end)) => {
					$out = $out.append((label, d))
					$at = end
				}
				Err(_) => {
					$go = Bool.False
				}
			}
		}
		($out, $at)
	}

	## The text of inlines with no markup (the `alt` of an image).
	plain : Piece, List(Inl) -> Piece
	plain = |pc, inls|
		inls.fold(
			{ bytes: [], pos: [] },
			|acc, i|
				match i {
					Text(s, e) => join(acc, sub(pc, s, e))
					Raw(s, e) => join(acc, sub(pc, s, e))
					Lit(_, bytes) => join(acc, { bytes, pos: bytes.map(|_| Pos.gen) })
					Unclosed(p) => join(acc, sub(pc, p, p + 1))
					Code(c) => join(acc, c)
					Soft(p) | Hard(p) => join(acc, { bytes: ['\n'], pos: [pos_at(pc, p)] })
					Emph(_, kids) | Strong(_, kids) => join(acc, plain(pc, kids))
					Link(_, _, _, kids) | Image(_, _, _, kids) => join(acc, plain(pc, kids))
					Auto(s, e, _) => join(acc, sub(pc, s, e))
					Delim(d) => join(acc, sub(pc, d.s, d.e))
					Bracket(b) => join(acc, sub(pc, b.at, b.at + if (b.image) 2 else 1))
				},
		)

	## The character reference at `i` (2.5): its UTF-8 bytes and the offset after it.
	char_ref : Piece, U64 -> Try((List(U8), U64), [No])
	char_ref = |pc, i| {
		n = pc.bytes.len()
		if byte(pc, i + 1) == '#' {
			hex = byte(pc, i + 2) == 'x' or byte(pc, i + 2) == 'X'
			s = if (hex) i + 3 else i + 2
			var $q = s
			var $v = 0
			while $q < n and (is_digit(byte(pc, $q)) or (hex and is_hex(byte(pc, $q)))) and $q - s < 8 {
				$v = $v * (if (hex) 16 else 10) + Entity.hex([byte(pc, $q)])
				$q = $q + 1
			}
			len = $q - s
			if len == 0 or len > (if (hex) 6 else 7) or byte(pc, $q) != ';' {
				Err(No)
			} else {
				ok = $v != 0 and $v <= 0x10FFFF and !($v >= 0xD800 and $v <= 0xDFFF)
				Ok((utf8(if (ok) $v else 0xFFFD), $q + 1))
			}
		} else {
			var $q = i + 1
			while $q < n and (is_alpha(byte(pc, $q)) or is_digit(byte(pc, $q))) and $q - i < 40 {
				$q = $q + 1
			}
			if $q == i + 1 or byte(pc, $q) != ';' {
				Err(No)
			} else {
				cps = Entity.lookup(Str.from_utf8_lossy(pc.bytes.sublist({ start: i + 1, len: $q - i })))
				if (cps.is_empty()) Err(No) else Ok((cps.fold([], |acc, c| acc.concat(utf8(c))), $q + 1))
			}
		}
	}

	## The bytes `s..e` with backslash escapes (2.4) and character references (2.5) as
	## their characters. With holes on, an escaped brace is `%7B` or `%7D`: a destination
	## keeps a hole `{e}` as it is, and an escaped brace is a literal one.
	decode : Piece, U64, U64, Bool -> Piece
	decode = |pc, s, e, holes| {
		var $out = { bytes: [], pos: [] }
		var $q = s
		while $q < e {
			b = byte(pc, $q)
			nb = byte(pc, $q + 1)
			if b == '\\' and is_punct(nb) and $q + 1 < e {
				$out =
					if holes and (nb == '{' or nb == '}') {
						join($out, { bytes: if (nb == '{') "%7B".to_utf8() else "%7D".to_utf8(), pos: [Pos.gen, Pos.gen, Pos.gen] })
					} else {
						join($out, Inline.sub(pc, $q + 1, $q + 2))
					}
				$q = $q + 2
			} else if b == '&' {
				match Inline.char_ref(Inline.sub(pc, 0, e), $q) {
					Ok((bytes, end)) => {
						$out = join($out, { bytes, pos: bytes.map(|_| Pos.gen) })
						$q = end
					}
					Err(_) => {
						$out = join($out, Inline.sub(pc, $q, $q + 1))
						$q = $q + 1
					}
				}
			} else {
				$out = join($out, Inline.sub(pc, $q, $q + 1))
				$q = $q + 1
			}
		}
		$out
	}

	## The bytes `s..e` of a piece.
	sub : Piece, U64, U64 -> Piece
	sub = |pc, s, e| { bytes: pc.bytes.sublist({ start: s, len: e - s }), pos: pc.pos.sublist({ start: s, len: e - s }) }

	## A label as the spec matches it (4.7): case folded (ASCII), white space runs as one
	## space, no white space at the ends.
	normalize : List(U8) -> Str
	normalize = |bytes| {
		words = bytes.map(|b| if (is_space(b)) ' ' else lower(b)).split_on(' ').keep_if(|w| !w.is_empty())
		Str.from_utf8_lossy(words.intersperse([' ']).join())
	}
}

## No match yet (a search goes on).
missing : [Ok(a), Err(e)] -> Bool
missing = |t|
	match t {
		Ok(_) => Bool.False
		Err(_) => Bool.True
	}

byte : Piece, U64 -> U8
byte = |pc, i| pc.bytes.get(i) ?? 0

pos_at : Piece, U64 -> U64
pos_at = |pc, i| pc.pos.get(i) ?? Pos.gen

join : Piece, Piece -> Piece
join = |a, b| { bytes: a.bytes.concat(b.bytes), pos: a.pos.concat(b.pos) }

is_space : U8 -> Bool
is_space = |b| b == ' ' or b == '\t' or b == '\n' or b == '\r' or b == 12 or b == 11

lower : U8 -> U8
lower = |b| if (b >= 'A' and b <= 'Z') b + 32 else b

is_alpha : U8 -> Bool
is_alpha = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

is_hex : U8 -> Bool
is_hex = |b| is_digit(b) or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')

## The UTF-8 bytes of a code point.
utf8 : U32 -> List(U8)
utf8 = |c| {
	b = |v| v.to_u8_wrap()
	if c < 0x80 {
		[b(c)]
	} else if c < 0x800 {
		[b(0xC0 + c // 64), b(0x80 + c % 64)]
	} else if c < 0x10000 {
		[b(0xE0 + c // 4096), b(0x80 + (c // 64) % 64), b(0x80 + c % 64)]
	} else {
		[b(0xF0 + c // 262144), b(0x80 + (c // 4096) % 64), b(0x80 + (c // 64) % 64), b(0x80 + c % 64)]
	}
}

is_punct : U8 -> Bool
is_punct = |b| (b >= '!' and b <= '/') or (b >= ':' and b <= '@') or (b >= '[' and b <= '`') or (b >= '{' and b <= '~')

# ---- the scan: tokens, code spans, raw HTML, autolinks, brackets and links ----

St : { pc : Piece, refs : Inline.Refs, holes : Bool, toks : List(Inl), text : U64, i : U64 }

## Text from `st.text` to `end` becomes a token.
flush : St, U64 -> St
flush = |st, end| if (end > st.text) { ..st, toks: st.toks.append(Text(st.text, end)), text: end } else st

## A token from `st.i` to `next`; the text goes on after it.
token : St, Inl, U64 -> St
token = |st, t, next| {
	s = flush(st, st.i)
	{ ..s, toks: s.toks.append(t), i: next, text: next }
}

scan : Piece, Inline.Refs, Bool -> List(Inl)
scan = |pc, refs, holes| {
	n = pc.bytes.len()
	var $st = { pc, refs, holes, toks: [], text: 0, i: 0 }
	while $st.i < n {
		i = $st.i
		b = byte(pc, i)
		$st =
			if b == '\\' {
				backslash($st)
			} else if b == '&' {
				reference($st)
			} else if b == '{' and holes {
				hole($st)
			} else if b == '`' {
				code_span($st)
			} else if b == '*' or b == '_' {
				delim($st)
			} else if b == '[' {
				token($st, Bracket({ at: i, image: Bool.False, active: Bool.True }), i + 1)
			} else if b == '!' and byte(pc, i + 1) == '[' {
				token($st, Bracket({ at: i, image: Bool.True, active: Bool.True }), i + 2)
			} else if b == ']' {
				close_bracket($st)
			} else if b == '<' {
				angle($st)
			} else if b == '\n' {
				line_end($st)
			} else {
				{ ..$st, i: i + 1 }
			}
	}
	flush($st, n).toks
}

## A line end in a paragraph: a soft break, or a hard break after two spaces or more
## (6.7); the spaces before it go.
line_end : St -> St
line_end = |st| {
	i = st.i
	var $s = i
	while $s > st.text and byte(st.pc, $s - 1) == ' ' {
		$s = $s - 1
	}
	s1 = flush(st, $s)
	brk = if (i - $s >= 2) Hard(i) else Soft(i)
	{ ..s1, toks: s1.toks.append(brk), i: i + 1, text: i + 1 }
}

## `\\`: a backslash escape (2.4), a hard break before a line end (6.7), or text.
backslash : St -> St
backslash = |st| {
	i = st.i
	nb = byte(st.pc, i + 1)
	if nb == '\n' and i + 1 < st.pc.bytes.len() {
		token(st, Hard(i), i + 2)
	} else if is_punct(nb) {
		token(st, Text(i + 1, i + 2), i + 2)
	} else {
		{ ..st, i: i + 1 }
	}
}

## `&`: an entity or numeric character reference (2.5), or text.
reference : St -> St
reference = |st|
	match Inline.char_ref(st.pc, st.i) {
		Ok((bytes, end)) => token(st, Lit(st.i, bytes), end)
		Err(_) => { ..st, i: st.i + 1 }
	}

## `{` with holes on: a boink hole, to its balanced `}` (the scan of zig/boink/src/lex.zig),
## copied as it is.
hole : St -> St
hole = |st|
	match Hole.close(st.pc.bytes, st.i + 1, st.pc.bytes.len()) {
		Ok(c) => token(st, Raw(st.i, c + 1), c + 1)
		Err(_) => token(st, Unclosed(st.i), st.i + 1)
	}

## A code span (6.1), or a backtick run as text.
code_span : St -> St
code_span = |st| {
	pc = st.pc
	n = pc.bytes.len()
	i = st.i
	len = run(pc, i, '`')
	# The next run of exactly `len` backticks.
	var $j = i + len
	var $found = Err(No)
	while $found |> missing and $j < n {
		if byte(pc, $j) == '`' {
			m = run(pc, $j, '`')
			if m == len {
				$found = Ok($j)
			}
			$j = $j + m
		} else {
			$j = $j + 1
		}
	}
	match $found {
		Ok(close) => {
			c0 = Inline.sub(pc, i + len, close)
			c1 = { ..c0, bytes: c0.bytes.map(|b| if (b == '\n') ' ' else b) }
			strip = c1.bytes.len() >= 2 and c1.bytes.first() == Ok(' ') and c1.bytes.last() == Ok(' ') and c1.bytes.any(|b| b != ' ')
			c2 = if (strip) Inline.sub(c1, 1, c1.bytes.len() - 1) else c1
			token(st, Code(c2), close + len)
		}
		Err(_) => { ..st, i: i + len }
	}
}

run : Piece, U64, U8 -> U64
run = |pc, i, ch| {
	var $n = 0
	while byte(pc, i + $n) == ch and i + $n < pc.bytes.len() {
		$n = $n + 1
	}
	$n
}

## A delimiter run of `*` or `_` (6.2): left- and right-flanking from the characters
## around it.
delim : St -> St
delim = |st| {
	pc = st.pc
	i = st.i
	ch = byte(pc, i)
	n = run(pc, i, ch)
	before = char_before(pc, i)
	after = char_after(pc, i + n)
	left = !after.space and (!after.punct or before.space or before.punct)
	right = !before.space and (!before.punct or after.space or after.punct)
	open = if (ch == '*') left else left and (!right or before.punct)
	close = if (ch == '*') right else right and (!left or after.punct)
	token(st, Delim({ ch, s: i, e: i + n, orig: n, open, close }), i + n)
}

## A character's class: Unicode white space or punctuation (ASCII, and the common blocks
## of other punctuation and symbols). The start and the end of the text count as space.
Class : { space : Bool, punct : Bool }

char_before : Piece, U64 -> Class
char_before = |pc, i|
	if i == 0 {
		{ space: Bool.True, punct: Bool.False }
	} else {
		var $s = i - 1
		while $s > 0 and (byte(pc, $s) >= 0x80 and byte(pc, $s) < 0xC0) {
			$s = $s - 1
		}
		classify(decode_char(pc, $s))
	}

char_after : Piece, U64 -> Class
char_after = |pc, i| if (i >= pc.bytes.len()) { space: Bool.True, punct: Bool.False } else classify(decode_char(pc, i))

## The code point of the UTF-8 character at `i`.
decode_char : Piece, U64 -> U32
decode_char = |pc, i| {
	b0 = byte(pc, i).to_u32()
	cont = |k| byte(pc, i + k).to_u32() % 64
	if b0 < 0x80 {
		b0
	} else if b0 < 0xE0 {
		(b0 % 32) * 64 + cont(1)
	} else if b0 < 0xF0 {
		(b0 % 16) * 4096 + cont(1) * 64 + cont(2)
	} else {
		(b0 % 8) * 262144 + cont(1) * 4096 + cont(2) * 64 + cont(3)
	}
}

classify : U32 -> Class
classify = |c| {
	space = c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 12 or c == 0xA0 or c == 0x1680 or (c >= 0x2000 and c <= 0x200A) or c == 0x202F or c == 0x205F or c == 0x3000
	punct =
		if c < 0x80 {
			is_punct(c.to_u8_wrap())
		} else {
			(c >= 0xA1 and c <= 0xBF) or c == 0xD7 or c == 0xF7 or (c >= 0x2010 and c <= 0x2027) or (c >= 0x2030 and c <= 0x205E) or (c >= 0x20A0 and c <= 0x20CF) or (c >= 0x3001 and c <= 0x3003) or (c >= 0x3008 and c <= 0x3011) or (c >= 0xFF01 and c <= 0xFF0F)
		}
	{ space, punct }
}

## `<`: an autolink (6.5), raw HTML (6.6), or text.
angle : St -> St
angle = |st| {
	pc = st.pc
	i = st.i
	n = pc.bytes.len()
	match autolink(pc, i) {
		Ok((end, email)) => token(st, Auto(i + 1, end - 1, email), end)
		Err(_) =>
			match raw_html(pc, i, n, st.holes) {
				Ok(end) => token(st, Raw(i, end), end)
				Err(_) => { ..st, i: i + 1 }
			}
	}
}

## An autolink at `i`: the offset after its `>`, and whether it is an e-mail address.
autolink : Piece, U64 -> Try((U64, Bool), [No])
autolink = |pc, i| {
	n = pc.bytes.len()
	# A URI: a scheme of 2 to 32 characters, `:`, no space, `<` or `>`.
	var $s = i + 1
	if is_alpha(byte(pc, $s)) {
		$s = $s + 1
		while $s < n and (is_alpha(byte(pc, $s)) or is_digit(byte(pc, $s)) or byte(pc, $s) == '+' or byte(pc, $s) == '.' or byte(pc, $s) == '-') {
			$s = $s + 1
		}
	}
	scheme = $s - (i + 1)
	if scheme >= 2 and scheme <= 32 and byte(pc, $s) == ':' {
		var $q = $s + 1
		while $q < n and byte(pc, $q) > ' ' and byte(pc, $q) != '<' and byte(pc, $q) != '>' {
			$q = $q + 1
		}
		if byte(pc, $q) == '>' and $q < n {
			return Ok(($q + 1, Bool.False))
		}
	}
	# An e-mail address.
	var $q = i + 1
	while $q < n and is_email_char(byte(pc, $q)) {
		$q = $q + 1
	}
	if $q == i + 1 or byte(pc, $q) != '@' {
		return Err(No)
	}
	var $labels = 0
	var $r = $q + 1
	var $ok = Bool.True
	while $ok {
		start = $r
		while $r < n and (is_alpha(byte(pc, $r)) or is_digit(byte(pc, $r)) or byte(pc, $r) == '-') and $r - start < 63 {
			$r = $r + 1
		}
		len = $r - start
		if len == 0 or byte(pc, start) == '-' or byte(pc, $r - 1) == '-' {
			$ok = Bool.False
			$labels = 0
		} else {
			$labels = $labels + 1
			if byte(pc, $r) == '.' {
				$r = $r + 1
			} else {
				$ok = Bool.False
			}
		}
	}
	if ($labels > 0 and byte(pc, $r) == '>' and $r < n) Ok(($r + 1, Bool.True)) else Err(No)
}

is_email_char : U8 -> Bool
is_email_char = |b| is_alpha(b) or is_digit(b) or ".!#$%&'*+/=?^_`{|}~-".to_utf8().contains(b)

## Raw HTML at `i` (6.6): a tag, a comment, a processing instruction, a declaration or a
## CDATA section. The offset after it.
raw_html : Piece, U64, U64, Bool -> Try(U64, [No])
raw_html = |pc, i, n, holes| {
	src = pc.bytes
	starts = |w| src.sublist({ start: i, len: w.count_utf8_bytes() }) == w.to_utf8()
	find = |from, w| {
		wb = w.to_utf8()
		var $j = from
		var $hit = Err(No)
		while $hit |> missing and $j + wb.len() <= n {
			if src.sublist({ start: $j, len: wb.len() }) == wb {
				$hit = Ok($j + wb.len())
			}
			$j = $j + 1
		}
		$hit
	}
	if starts("<!-->") {
		Ok(i + 5)
	} else if starts("<!--->") {
		Ok(i + 6)
	} else if starts("<!--") {
		find(i + 4, "-->")
	} else if starts("<?") {
		find(i + 2, "?>")
	} else if starts("<![CDATA[") {
		find(i + 9, "]]>")
	} else if starts("<!") and is_alpha(byte(pc, i + 2)) {
		find(i + 2, ">")
	} else {
		Tag.whole(src, i, n, holes)
	}
}

# ---- links (6.3) ----

## `]`: the link or image that it closes, or text.
close_bracket : St -> St
close_bracket = |st| {
	i = st.i
	s0 = flush(st, i)
	match s0.toks.find_last_index(|t| is_bracket(t)) {
		Err(_) => { ..s0, i: i + 1 }
		Ok(o) => {
			opener = match s0.toks.get(o) {
				Ok(Bracket(b)) => b
				_ => { at: 0, image: Bool.False, active: Bool.False }
			}
			# A bracket that cannot open a link (inside a link) is text.
			as_bad = { ..s0, toks: s0.toks.update(o, |_| Text(opener.at, opener.at + if (opener.image) 2 else 1)) ?? s0.toks, i: i + 1 }
			if !opener.active {
				{ ..as_bad, text: i }
			} else {
				text_start = opener.at + if (opener.image) 2 else 1
				match link_tail(s0, text_start, i) {
					Ok((ldest, ltitle, end)) => {
						kids = emphasis(s0.toks.drop_first(o + 1))
						node = if (opener.image) Image(opener.at, ldest, ltitle, kids) else Link(opener.at, ldest, ltitle, kids)
						before = s0.toks.take_first(o)
						# No link in a link: the brackets before a link cannot open one.
						before2 = if (opener.image) before else before.map(
							|t| match t {
								Bracket(b) if !b.image => Bracket({ ..b, active: Bool.False })
								_ => t
							},
						)
						{ ..s0, toks: before2.append(node), i: end, text: end }
					}
					Err(_) => { ..as_bad, text: i }
				}
			}
		}
	}
}

is_bracket : Inl -> Bool
is_bracket = |t|
	match t {
		Bracket(_) => Bool.True
		_ => Bool.False
	}

## What follows the `]` at `i` of a link text that starts at `text_start`: an inline link
## (destination and title), or a reference (full, collapsed, shortcut). The destination,
## title and the offset after the link.
link_tail : St, U64, U64 -> Try((Piece, Piece, U64), [No])
link_tail = |st, text_start, i| {
	pc = st.pc
	n = pc.bytes.len()
	inline_link =
		if byte(pc, i + 1) == '(' {
			p0 = ws(pc, i + 2, n)
			match dest(pc, p0, n, st.holes) {
				Ok((d, p1)) => {
					p2 = ws(pc, p1, n)
					t = if (p2 > p1) title(pc, p2, n) else Err(No)
					(ti, p3) =
						match t {
							Ok((tt, q)) => (tt, ws(pc, q, n))
							Err(_) => ({ bytes: [], pos: [] }, p2)
						}
					if (byte(pc, p3) == ')' and p3 < n) Ok((d, ti, p3 + 1)) else Err(No)
				}
				Err(_) => Err(No)
			}
		} else {
			Err(No)
		}
	match inline_link {
		Ok(r) => Ok(r)
		Err(_) => {
			# A reference: `[label]` after the text, `[]`, or nothing.
			(label, end) =
				match label_at(pc, i + 1, n) {
					Ok((s, e)) if e > s + 2 => (pc.bytes.sublist({ start: s + 1, len: e - s - 2 }), e)
					Ok((_, e)) => (pc.bytes.sublist({ start: text_start, len: i - text_start }), e)
					Err(_) => (pc.bytes.sublist({ start: text_start, len: i - text_start }), i + 1)
				}
			match st.refs.get(Inline.normalize(label)) {
				Ok(d) => Ok((d.dest, d.title, end))
				Err(_) => Err(No)
			}
		}
	}
}

## Spaces, tabs and at most one line end, from `i`.
ws : Piece, U64, U64 -> U64
ws = |pc, i, n| {
	var $q = i
	var $lines = 0
	while $q < n and is_space(byte(pc, $q)) and ($lines == 0 or byte(pc, $q) != '\n') {
		if byte(pc, $q) == '\n' {
			$lines = $lines + 1
		}
		$q = $q + 1
	}
	$q
}

## A link label at `i` (`[...]`, 4.7): its range with the brackets.
label_at : Piece, U64, U64 -> Try((U64, U64), [No])
label_at = |pc, i, n|
	if byte(pc, i) != '[' {
		Err(No)
	} else {
		var $q = i + 1
		var $bad = Bool.False
		while !$bad and $q < n and byte(pc, $q) != ']' {
			b = byte(pc, $q)
			if b == '[' {
				$bad = Bool.True
			} else if b == '\\' and is_punct(byte(pc, $q + 1)) {
				$q = $q + 2
			} else {
				$q = $q + 1
			}
		}
		if $bad or $q >= n or $q - i > 1000 {
			Err(No)
		} else {
			# A label of the text between the brackets must have a character that is not
			# white space, unless it is `[]` (collapsed).
			inner = pc.bytes.sublist({ start: i + 1, len: $q - i - 1 })
			if (inner.is_empty() or inner.any(|b| !is_space(b))) Ok((i, $q + 1)) else Err(No)
		}
	}

## A link destination at `i` (6.3): its text (backslash escapes removed) and the offset
## after it.
dest : Piece, U64, U64, Bool -> Try((Piece, U64), [No])
dest = |pc, i, n, holes|
	if byte(pc, i) == '<' {
		var $q = i + 1
		var $bad = Bool.False
		while !$bad and $q < n and byte(pc, $q) != '>' {
			b = byte(pc, $q)
			if b == '\n' or b == '<' {
				$bad = Bool.True
			} else if b == '\\' and is_punct(byte(pc, $q + 1)) {
				$q = $q + 2
			} else {
				$q = $q + 1
			}
		}
		if ($bad or $q >= n) Err(No) else Ok((Inline.decode(pc, i + 1, $q, holes), $q + 1))
	} else {
		var $q = i
		var $depth = 0
		var $go = Bool.True
		while $go and $q < n {
			b = byte(pc, $q)
			if b <= ' ' or b == 127 {
				$go = Bool.False
			} else if b == '\\' and is_punct(byte(pc, $q + 1)) {
				$q = $q + 2
			} else if b == '(' {
				$depth = $depth + 1
				$q = $q + 1
			} else if b == ')' {
				if $depth == 0 {
					$go = Bool.False
				} else {
					$depth = $depth - 1
					$q = $q + 1
				}
			} else if holes and b == '{' {
				match Hole.close(pc.bytes, $q + 1, n) {
					Ok(c) => {
						$q = c + 1
					}
					Err(_) => {
						$q = $q + 1
					}
				}
			} else {
				$q = $q + 1
			}
		}
		if ($depth != 0 or ($q == i and byte(pc, $q) != ')')) Err(No) else Ok((Inline.decode(pc, i, $q, holes), $q))
	}

## A link title at `i` (6.3): `"..."`, `'...'` or `(...)`; its text and the offset after it.
title : Piece, U64, U64 -> Try((Piece, U64), [No])
title = |pc, i, n| {
	b = byte(pc, i)
	close = if (b == '(') ')' else b
	if b != '"' and b != '\'' and b != '(' {
		Err(No)
	} else {
		var $q = i + 1
		var $bad = Bool.False
		while !$bad and $q < n and byte(pc, $q) != close {
			c = byte(pc, $q)
			if c == '\\' and is_punct(byte(pc, $q + 1)) {
				$q = $q + 2
			} else if b == '(' and c == '(' {
				$bad = Bool.True
			} else {
				$q = $q + 1
			}
		}
		if ($bad or $q >= n) Err(No) else Ok((Inline.decode(pc, i + 1, $q, Bool.False), $q + 1))
	}
}

## A link reference definition at `at` (4.7): its normalized label, its destination and
## title, and the offset after its line.
ref_def : Piece, U64 -> Try((Str, Inline.Def, U64), [No])
ref_def = |pc, at| {
	n = pc.bytes.len()
	(ls, le) = label_at(pc, at, n)?
	label = Inline.normalize(pc.bytes.sublist({ start: ls + 1, len: le - ls - 2 }))
	if label == "" or byte(pc, le) != ':' {
		return Err(No)
	}
	p0 = ws(pc, le + 1, n)
	(d, p1) = dest(pc, p0, n, Bool.False)?
	if p1 == p0 and byte(pc, p0) != '<' {
		return Err(No)
	}
	# The rest of a line: spaces or tabs, then its end.
	line_rest = |q| {
		var $r = q
		while $r < n and (byte(pc, $r) == ' ' or byte(pc, $r) == '\t') {
			$r = $r + 1
		}
		if ($r == n) Ok($r) else if (byte(pc, $r) == '\n') Ok($r + 1) else Err(No)
	}
	p2 = ws(pc, p1, n)
	with_title =
		if p2 > p1 {
			match title(pc, p2, n) {
				Ok((t, p3)) => line_rest(p3) |> Try.map_ok(|end| (t, end))
				Err(_) => Err(No)
			}
		} else {
			Err(No)
		}
	match with_title {
		Ok((t, end)) => Ok((label, { dest: d, title: t }, end))
		Err(_) =>
			match line_rest(p1) {
				Ok(end) => Ok((label, { dest: d, title: { bytes: [], pos: [] } }, end))
				Err(_) => Err(No)
			}
	}
}

# ---- emphasis (6.2, appendix A "process emphasis") ----

## The delimiter runs of a token list matched into emphasis and strong emphasis, from the
## first closer on; what does not match is text.
emphasis : List(Inl) -> List(Inl)
emphasis = |toks0| {
	var $toks = toks0
	var $c = 0
	while $c < $toks.len() {
		match $toks.get($c) {
			Ok(Delim(cl)) if cl.close and cl.e > cl.s =>
				match find_opener($toks, $c, cl) {
					Ok(o) => {
						op = match $toks.get(o) {
							Ok(Delim(d)) => d
							_ => cl
						}
						use = if (op.e - op.s >= 2 and cl.e - cl.s >= 2) 2 else 1
						inner = $toks.sublist({ start: o + 1, len: $c - o - 1 }) |> as_text
						at = op.e - use
						node = if (use == 2) Strong(at, inner) else Emph(at, inner)
						op2 = { ..op, e: op.e - use }
						cl2 = { ..cl, s: cl.s + use }
						pre = $toks.take_first(o)
						head = if (op2.e > op2.s) pre.append(Delim(op2)) else pre
						tail = $toks.drop_first($c + 1)
						with_node = head.append(node)
						# The closer, if it has delimiters left, is the next to match.
						$c = with_node.len()
						$toks = if (cl2.e > cl2.s) with_node.append(Delim(cl2)).concat(tail) else with_node.concat(tail)
					}
					Err(_) => {
						# No opener: a run that cannot open is text from now on.
						if !cl.open {
							$toks = $toks.update($c, |_| Delim({ ..cl, close: Bool.False })) ?? $toks
						}
						$c = $c + 1
					}
				}
			_ => {
				$c = $c + 1
			}
		}
	}
	as_text($toks)
}

## The nearest opener before `c` for the closer `cl`, with the rule of three (6.2, rules 9
## and 10).
find_opener : List(Inl), U64, { ch : U8, s : U64, e : U64, orig : U64, open : Bool, close : Bool } -> Try(U64, [No])
find_opener = |toks, c, cl| {
	var $o = c
	var $found = Err(No)
	while $found |> missing and $o > 0 {
		$o = $o - 1
		match toks.get($o) {
			Ok(Delim(op)) if op.ch == cl.ch and op.open and op.e > op.s => {
				both = op.close or cl.open
				three = (op.orig + cl.orig) % 3 == 0 and !(op.orig % 3 == 0 and cl.orig % 3 == 0)
				if !(both and three) {
					$found = Ok($o)
				}
			}
			_ => {}
		}
	}
	$found
}

## Delimiter runs and brackets left over are text.
as_text : List(Inl) -> List(Inl)
as_text = |toks|
	toks.map(
		|t|
			match t {
				Delim(d) => Text(d.s, d.e)
				Bracket(b) => Text(b.at, b.at + if (b.image) 2 else 1)
				_ => t
			},
	)

expect Inline.normalize("  Foo\n\t BAR ".to_utf8()) == "foo bar"

# The rule of three: `*foo**bar*` is one emphasis, not strong emphasis.
expect {
	pc = { bytes: "*foo**bar*".to_utf8(), pos: [] }
	match Inline.parse(pc, Dict.empty(), Bool.False) {
		[Emph(_, kids)] => kids.len() == 3
		_ => Bool.False
	}
}
