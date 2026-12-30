## The writer of the `.boink` text and its map to the `.md` file (map v2,
## zig/boink/src/srcmap.zig). Text copied from the source goes in runs: one run per stretch
## of bytes that is contiguous in both files and on one line of each. A run breaks where the
## plugin changes the text (an escape such as `{` to `&#123;`). Text the plugin writes (a
## tag, an escape) gets an anchor: boink maps a position that no run covers to the last
## anchor before it.
import md.Pos
import md.Src

Out :: [].{

	## Text with the source offset of each byte (`gen` for a byte the plugin made).
	Piece : Src.Piece

	Run : { line : U64, col : U64, at : U64, len : U64 }

	Anchor : { line : U64, col : U64, at : U64 }

	## An error at a source byte offset.
	Err : { at : U64, title : Str, text : Str }

	## The writer: the output so far, the position after it (1-based), the runs and anchors
	## (source byte offsets), the source offset that would make the last run longer, and the
	## errors found while writing.
	W : { out : List(U8), line : U64, col : U64, runs : List(Run), anchors : List(Anchor), next : U64, errs : List(Err) }

	## How a piece is written: `Text` escapes `< > & " { }` as entities; `Verbatim` copies.
	Mode : [Text, Verbatim]

	## The source offset of a byte that the plugin made.
	gen : U64
	gen = Pos.gen

	empty : W
	empty = { out: [], line: 1, col: 1, runs: [], anchors: [], next: Out.gen, errs: [] }

	## An error at the source offset `at`.
	err : W, U64, Str, Str -> W
	err = |w, at, title, msg| { ..w, errs: w.errs.append({ at, title, text: msg }) }

	## Text that the plugin writes.
	put : W, Str -> W
	put = |w, s| put_bytes(w, s.to_utf8())

	## Text that the plugin writes for the source at `at` (a tag): an anchor, then the text.
	put_at : W, Str, U64 -> W
	put_at = |w, s, at| put(anchor(w, at), s)

	## A new line, unless the output is empty or ends with one.
	cr : W -> W
	cr = |w|
		match w.out.last() {
			Ok(b) if b != '\n' => put(w, "\n")
			_ => w
		}

	## The bytes `s..e` of a piece.
	piece : W, Piece, U64, U64, Mode -> W
	piece = |w, pc, s, e, mode| {
		var $w = w
		var $i = s
		while $i < e {
			b = pc.bytes.get($i) ?? 0
			p = pc.pos.get($i) ?? gen
			esc = match mode {
				Text => escape(b)
				Verbatim => ""
			}
			$w =
				if esc != "" {
					put(anchor($w, p), esc)
				} else if p == gen or b == '\n' {
					put_bytes($w, [b])
				} else {
					copy($w, b, p)
				}
			$i = $i + 1
		}
		$w
	}

	## A whole piece.
	all : W, Piece, Mode -> W
	all = |w, pc, mode| piece(w, pc, 0, pc.bytes.len(), mode)

	## The text of the output.
	text : W -> Str
	text = |w| Str.from_utf8_lossy(w.out)

	## A text as `Text` mode writes it.
	escaped : Str -> Str
	escaped = |s| Out.text(Out.all(Out.empty, { bytes: s.to_utf8(), pos: s.to_utf8().map(|_| Out.gen) }, Text))
}

## The entity for a byte that boink's markup would read (or `""`).
escape : U8 -> Str
escape = |b|
	if b == '<' {
		"&lt;"
	} else if b == '>' {
		"&gt;"
	} else if b == '&' {
		"&amp;"
	} else if b == '"' {
		"&quot;"
	} else if b == '{' {
		"&#123;"
	} else if b == '}' {
		"&#125;"
	} else {
		""
	}

anchor : Out.W, U64 -> Out.W
anchor = |w, at| if (at == Out.gen) w else { ..w, anchors: w.anchors.append({ line: w.line, col: w.col, at }) }

put_bytes : Out.W, List(U8) -> Out.W
put_bytes = |w, bytes| {
	var $line = w.line
	var $col = w.col
	for b in bytes {
		if b == '\n' {
			$line = $line + 1
			$col = 1
		} else {
			$col = $col + 1
		}
	}
	{ ..w, out: w.out.concat(bytes), line: $line, col: $col, next: Out.gen }
}

## One byte copied from the source offset `p`: the last run grows, or a new run starts.
copy : Out.W, U8, U64 -> Out.W
copy = |w, b, p| {
	runs =
		if p == w.next {
			n = w.runs.len() - 1
			w.runs.update(n, |r| { ..r, len: r.len + 1 }) ?? w.runs
		} else {
			w.runs.append({ line: w.line, col: w.col, at: p, len: 1 })
		}
	{ ..w, out: w.out.append(b), col: w.col + 1, runs, next: p + 1 }
}

mk_piece : Str -> Out.Piece
mk_piece = |s| {
	b = s.to_utf8()
	{ bytes: b, pos: b.map_with_index(|_, i| i) }
}

expect {
	w = Out.all(Out.put(Out.empty, "<p>"), mk_piece("a{b}c"), Text)
	Out.text(w) == "<p>a&#123;b&#125;c" and w.runs == [{ line: 1, col: 4, at: 0, len: 1 }, { line: 1, col: 11, at: 2, len: 1 }, { line: 1, col: 18, at: 4, len: 1 }] and w.anchors.len() == 2
}
expect {
	w = Out.all(Out.empty, mk_piece("ab\ncd"), Verbatim)
	w.runs == [{ line: 1, col: 1, at: 0, len: 2 }, { line: 2, col: 1, at: 3, len: 2 }]
}
