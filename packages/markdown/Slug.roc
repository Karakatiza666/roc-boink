## Heading ids: the text of inlines, the GitHub slug, and the next free id. Exposed for the
## build plugin, not stable. `Md.slug` is the stable name of `slug`.
import Inline exposing [Inl]
import Pos exposing [Piece]

Slug :: [].{

	## The text of the inlines, as a reader sees it: no tags, references decoded.
	text_of : Piece, List(Inl) -> List(U8)
	text_of = |pc, items|
		items.fold(
			[],
			|acc, i|
				match i {
					Text(s, e) | Auto(s, e, _) => acc.concat(Inline.sub(pc, s, e).bytes)
					Lit(_, bytes) => acc.concat(bytes)
					Code(c) => acc.concat(c.bytes)
					Soft(_) | Hard(_) => acc.append(' ')
					Emph(_, kids) | Strong(_, kids) => acc.concat(Slug.text_of(pc, kids))
					Link(_, _, _, kids) | Image(_, _, _, kids) => acc.concat(Slug.text_of(pc, kids))
					Delim(d) => acc.concat(Inline.sub(pc, d.s, d.e).bytes)
					Bracket(b) => acc.concat(Inline.sub(pc, b.at, b.at + if (b.image) 2 else 1).bytes)
					Raw(_, _) | Unclosed(_) => acc
				},
		)

	## The slug of a heading's text (the rule of GitHub's heading anchors, for ASCII): ASCII
	## letters in lower case; digits, `-` and `_` kept; each space, tab or line end a `-`; other
	## ASCII characters left out; bytes of other characters (UTF-8) kept as they are.
	slug : List(U8) -> Str
	slug = |bytes| {
		out = bytes.fold(
			[],
			|acc, c|
				if c >= 'A' and c <= 'Z' {
					acc.append(c + 32)
				} else if (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '-' or c == '_' or c >= 128 {
					acc.append(c)
				} else if c == ' ' or c == '\t' or c == '\n' {
					acc.append('-')
				} else {
					acc
				},
		)
		Str.from_utf8_lossy(out)
	}

	## `base` when `used` has no such id, else `base-1`, `base-2`, ... the first one that it has not.
	free : Set(Str), Str -> Str
	free = |used, base| {
		var $id = base
		var $k = 1.U64
		while used.contains($id) {
			$id = "${base}-${$k.to_str()}"
			$k = $k + 1
		}
		$id
	}
}
