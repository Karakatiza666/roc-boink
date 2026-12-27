## The offset layer: source lines (`Seg`) to pieces with source offsets, link reference
## definitions of a document, and cell and info string helpers. Exposed for the build
## plugin, not stable. The plugin and `Tree` share it.
import Block exposing [Node, Seg]
import Inline
import Pos

Src :: [].{

	## Text with the source offset of each byte (`Pos.gen` for a byte that was made).
	Piece : Pos.Piece

	## The first word of a code block's info string (the language), with its escapes and
	## character references decoded.
	info_word : List(U8), Seg -> Piece
	info_word = |src, info| {
		p = Src.seg_piece(src, info)
		n = p.bytes.find_first_index(|b| b == ' ' or b == '\t') ?? p.bytes.len()
		Inline.decode(p, 0, n, Bool.False)
	}

	## The info string of a code block after its first word, decoded and trimmed.
	info_rest : List(U8), Seg -> Piece
	info_rest = |src, info| {
		p = Src.seg_piece(src, info)
		var $s = p.bytes.find_first_index(is_ws) ?? p.bytes.len()
		var $e = p.bytes.len()
		while $s < $e and is_ws(p.bytes.get($s) ?? 0) {
			$s = $s + 1
		}
		while $s < $e and is_ws(p.bytes.get($e - 1) ?? 0) {
			$e = $e - 1
		}
		Inline.decode(p, $s, $e, Bool.False)
	}

	## A piece of one line: its pad as written spaces, then its bytes.
	seg_piece : List(U8), Seg -> Piece
	seg_piece = |src, s| {
		pad = List.repeat(' ', s.pad)
		{
			bytes: pad.concat(src.sublist({ start: s.at, len: s.len })),
			pos: List.repeat(Pos.gen, s.pad).concat(range(s.at, s.len)),
		}
	}

	## The lines of a paragraph, joined by written line ends, without final white space.
	segs_piece : List(U8), List(Seg) -> Piece
	segs_piece = |src, segs| {
		joined =
			segs.fold_with_index(
				{ bytes: [], pos: [] },
				|acc, s, i| {
					p = Src.seg_piece(src, s)
					if i == 0 {
						p
					} else {
						{ bytes: acc.bytes.append('\n').concat(p.bytes), pos: acc.pos.append(Pos.gen).concat(p.pos) }
					}
				},
			)
		var $n = joined.bytes.len()
		while $n > 0 and is_ws(joined.bytes.get($n - 1) ?? 0) {
			$n = $n - 1
		}
		{ bytes: joined.bytes.take_first($n), pos: joined.pos.take_first($n) }
	}

	## The link reference definitions of the paragraphs of `nodes`; the first of a label wins.
	collect : List(U8), List(Node), Inline.Refs -> Inline.Refs
	collect = |src, nodes, refs|
		nodes.fold(
			refs,
			|acc, n|
				match n.kind {
					Para(segs) => {
						(ds, _) = Inline.defs(Src.segs_piece(src, segs))
						ds.fold(acc, |a, (k, d)| if (a.contains(k)) a else a.insert(k, d))
					}
					Quote(kids) | Item(kids) => Src.collect(src, kids, acc)
					Lst(_, _, _, items) => Src.collect(src, items, acc)
					_ => acc
				},
		)

	## A cell's text with each `\|` as `|`.
	unpipe : Piece -> Piece
	unpipe = |pc|
		pc.bytes.fold_with_index(
			{ bytes: [], pos: [] },
			|acc, b, i|
				if b == '\\' and pc.bytes.get(i + 1) == Ok('|') {
					acc
				} else {
					{ bytes: acc.bytes.append(b), pos: acc.pos.append(pc.pos.get(i) ?? Pos.gen) }
				},
		)
}

is_ws : U8 -> Bool
is_ws = |b| b == ' ' or b == '\t'

## The offsets `at` to `at + n - 1`.
range : U64, U64 -> List(U64)
range = |at, n| {
	var $out = List.with_capacity(n)
	var $i = 0
	while $i < n {
		$out = $out.append(at + $i)
		$i = $i + 1
	}
	$out
}
