## The text layer: the blocks and inlines of the parser (`Block.Node`, `Inline.Inl`, offsets
## into the source) as a plain tree with text (`Tree.Block`, `Tree.Inline`). `Md` names the
## types and `parse` for users; this module holds them because `parse` builds them (a module
## cannot import a module that imports it).
##
## AL1 to AL7: with `autolinks`, `Autolink` links the bare URLs and emails of each `Text`.
## Rules: BM1 adjacent text joins into one `Text`, a `Soft` stays a `Soft`. BM2 reference
## definitions are collected from the whole document, the first of a label wins, and a
## paragraph loses its definitions. BM3 a code block has the info string and the lines joined
## by `\n`. BM4 a table cell has each `\|` as `|`, a short row gets empty cells, extra cells
## go. BM5 a heading id is the slug of its text, `-1`, `-2` for a repeat. BM6 `max_depth`
## limits the nesting of containers and of emphasis and links. BM7 the input is a `Str`, and
## the parser cuts only at ASCII bytes, so every text is valid UTF-8.
import Autolink
import Block exposing [Node, Seg]
import Inline exposing [Inl]
import Pos exposing [Piece]
import Slug
import Src

Tree :: [].{

	## The alignment of a table column.
	Align : [Plain, Left, Center, Right]

	## A block. `Md.Block` is this type.
	Block := [
		Para(List(Tree.Inline)),
		Heading({ level : U8, id : Str, content : List(Tree.Inline) }),
		Rule,
		Code({ info : Str, text : Str }),
		Html(Str),
		Quote(List(Tree.Block)),
		List({ ordered : Bool, start : U64, tight : Bool, items : List(List(Tree.Block)) }),
		Table({ aligns : List(Tree.Align), head : List(List(Tree.Inline)), rows : List(List(List(Tree.Inline))) }),
	].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## An inline. `Md.Inline` is this type.
	Inline := [
		Text(Str),
		Code(Str),
		Soft,
		Hard,
		Emph(List(Tree.Inline)),
		Strong(List(Tree.Inline)),
		Link({ dest : Str, title : Str, content : List(Tree.Inline), auto : [No, Angle, Email, Extended] }),
		Image({ src : Str, title : Str, alt : Str }),
		Html(Str),
	].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## The blocks of a text (the rules above).
	parse : Str, { tables : Bool, autolinks : Bool, ids : Bool, max_depth : U64 } -> List(Tree.Block)
	parse = |text, opts| {
		src = text.to_utf8()
		nodes = Block.parse(src, 0, Bool.False, opts.tables)
		refs = Src.collect(src, nodes, Dict.empty())
		bs = blocks({ src, refs, max: opts.max_depth, auto: opts.autolinks }, nodes, 0)
		if (opts.ids) Tree.with_ids(bs, Set.from_list([])).0 else bs
	}

	## The text of inlines with no markup.
	plain : List(Tree.Inline) -> Str
	plain = |items|
		items.fold(
			"",
			|acc, i|
				match i {
					Text(s) | Code(s) => acc.concat(s)
					Soft | Hard => acc.concat(" ")
					Emph(kids) | Strong(kids) => acc.concat(Tree.plain(kids))
					Link(l) => acc.concat(Tree.plain(l.content))
					Image(m) => acc.concat(m.alt)
					Html(_) => acc
				},
		)

	## The blocks with the ids of their headings (`used`: the ids so far), in document order.
	with_ids : List(Tree.Block), Set(Str) -> (List(Tree.Block), Set(Str))
	with_ids = |bs, used0| {
		var $used = used0
		var $out = []
		for b in bs {
			match b {
				Heading(h) => {
					base = Slug.slug(Tree.plain(h.content).to_utf8())
					if base.is_empty() {
						$out = $out.append(b)
					} else {
						id = Slug.free($used, base)
						$used = $used.insert(id)
						$out = $out.append(Tree.Block.Heading({ ..h, id }))
					}
				}
				Quote(kids) => {
					(ks, u) = Tree.with_ids(kids, $used)
					$used = u
					$out = $out.append(Tree.Block.Quote(ks))
				}
				List(l) => {
					var $items = []
					for it in l.items {
						(ks, u) = Tree.with_ids(it, $used)
						$used = u
						$items = $items.append(ks)
					}
					$out = $out.append(Tree.Block.List({ ..l, items: $items }))
				}
				_ => {
					$out = $out.append(b)
				}
			}
		}
		($out, $used)
	}
}

Ctx : { src : List(U8), refs : Inline.Refs, max : U64, auto : Bool }

str : List(U8) -> Str
str = |bytes| Str.from_utf8_lossy(bytes)

lines : List(U8), List(Seg) -> Str
lines = |src, segs| Str.join_with(segs.map(|s| str(Src.seg_piece(src, s).bytes)), "\n")

blocks : Ctx, List(Node), U64 -> List(Tree.Block)
blocks = |ctx, nodes, d| nodes.join_map(|n| block(ctx, n, d))

## The blocks of one node at container depth `d`.
block : Ctx, Node, U64 -> List(Tree.Block)
block = |ctx, n, d|
	match n.kind {
		Para(segs) => {
			pc = Src.segs_piece(ctx.src, segs)
			(_, start) = Inline.defs(pc)
			body = Inline.sub(pc, start, pc.bytes.len())
			if (body.bytes.is_empty()) [] else [Tree.Block.Para(inlines(ctx, body, 0))]
		}
		Heading(level, segs) => {
			pc = Src.segs_piece(ctx.src, segs)
			[Tree.Block.Heading({ level: level.to_u8_wrap(), id: "", content: inlines(ctx, pc, 0) })]
		}
		Rule => [Tree.Block.Rule]
		Code(info, segs) => {
			ip = Src.seg_piece(ctx.src, info)
			[Tree.Block.Code({ info: str(Inline.decode(ip, 0, ip.bytes.len(), Bool.False).bytes), text: lines(ctx.src, segs) })]
		}
		Html(segs) | Line(segs) => [Tree.Block.Html(lines(ctx.src, segs))]
		Quote(kids) => if (d >= ctx.max) blocks(ctx, kids, d) else [Tree.Block.Quote(blocks(ctx, kids, d + 1))]
		Item(kids) => blocks(ctx, kids, d)
		Lst(ordered, start0, tight, items) =>
			if d >= ctx.max {
				items.join_map(|it| item(ctx, it, d))
			} else {
				[Tree.Block.List({ ordered, start: if (ordered) start0 else 1, tight, items: items.map(|it| item(ctx, it, d + 1)) })]
			}

		Table(aligns, head, rows) => {
			cols = aligns.len()
			[Tree.Block.Table({ aligns, head: row(ctx, head, cols), rows: rows.map(|r| row(ctx, r, cols)) })]
		}
	}

## The blocks of a list item.
item : Ctx, Node, U64 -> List(Tree.Block)
item = |ctx, n, d|
	match n.kind {
		Item(kids) => blocks(ctx, kids, d)
		_ => block(ctx, n, d)
	}

## The cells of a table row: `cols` cells, short rows padded, extra cells dropped (BM4).
row : Ctx, Seg, U64 -> List(List(Tree.Inline))
row = |ctx, r, cols| {
	cs = Block.cells(ctx.src, r.at, r.at + r.len, Bool.False)
	List.repeat(0, cols).map_with_index(
		|_, i|
			match cs.get(i) {
				Ok(c) => inlines(ctx, Src.unpipe(Src.seg_piece(ctx.src, c)), 0)
				Err(_) => []
			},
	)
}

## The inlines of a piece, with the adjacent text joined (BM1) and, with `autolinks`, the bare URLs and emails linked (AL1).
inlines : Ctx, Piece, U64 -> List(Tree.Inline)
inlines = |ctx, pc, d| {
	items = join(convert(ctx, pc, Inline.parse(pc, ctx.refs, Bool.False), d))
	if (ctx.auto) auto_links(items, d, ctx.max) else items
}

## The inlines with links in their `Text`, also in `Emph` and `Strong`; never in a `Link`, and not deeper than `max`.
auto_links : List(Tree.Inline), U64, U64 -> List(Tree.Inline)
auto_links = |items, d, max|
	items.join_map(
		|i|
			match i {
				Text(s) => if (d >= max) [i] else link_text(s)
				Emph(kids) => [Tree.Inline.Emph(auto_links(kids, d + 1, max))]
				Strong(kids) => [Tree.Inline.Strong(auto_links(kids, d + 1, max))]
				_ => [i]
			},
	)

## A text cut into `Text` and the `Link`s of `Autolink.scan` (AL7).
link_text : Str -> List(Tree.Inline)
link_text = |s| {
	bytes = s.to_utf8()
	spans = Autolink.scan(bytes)
	if spans.is_empty() {
		[Tree.Inline.Text(s)]
	} else {
		var $out = []
		var $at = 0
		for l in spans {
			if l.s > $at {
				$out = $out.append(Tree.Inline.Text(str(bytes.sublist({ start: $at, len: l.s - $at }))))
			}
			t = str(bytes.sublist({ start: l.s, len: l.e - l.s }))
			$out = $out.append(Tree.Inline.Link({ dest: l.dest, title: "", content: [Tree.Inline.Text(t)], auto: Extended }))
			$at = l.e
		}
		if $at < bytes.len() {
			$out = $out.append(Tree.Inline.Text(str(bytes.drop_first($at))))
		}
		$out
	}
}

convert : Ctx, Piece, List(Inl), U64 -> List(Tree.Inline)
convert = |ctx, pc, list, d| list.join_map(|i| one(ctx, pc, i, d))

one : Ctx, Piece, Inl, U64 -> List(Tree.Inline)
one = |ctx, pc, i, d|
	match i {
		Text(s, e) => [Tree.Inline.Text(str(Inline.sub(pc, s, e).bytes))]
		Raw(s, e) => [Tree.Inline.Html(str(Inline.sub(pc, s, e).bytes))]
		Lit(_, bytes) => [Tree.Inline.Text(str(bytes))]
		Unclosed(at) => [Tree.Inline.Text(str(Inline.sub(pc, at, at + 1).bytes))]
		Code(c) => [Tree.Inline.Code(str(c.bytes))]
		Soft(_) => [Tree.Inline.Soft]
		Hard(_) => [Tree.Inline.Hard]
		Emph(_, kids) => if (d >= ctx.max) convert(ctx, pc, kids, d) else [Tree.Inline.Emph(join(convert(ctx, pc, kids, d + 1)))]
		Strong(_, kids) => if (d >= ctx.max) convert(ctx, pc, kids, d) else [Tree.Inline.Strong(join(convert(ctx, pc, kids, d + 1)))]
		Link(_, dest, title, kids) =>
			if d >= ctx.max {
				convert(ctx, pc, kids, d)
			} else {
				[Tree.Inline.Link({ dest: str(dest.bytes), title: str(title.bytes), content: join(convert(ctx, pc, kids, d + 1)), auto: No })]
			}

		Image(_, dest, title, kids) => [Tree.Inline.Image({ src: str(dest.bytes), title: str(title.bytes), alt: str(Inline.plain(pc, kids).bytes) })]
		Auto(s, e, email) => {
			t = str(Inline.sub(pc, s, e).bytes)
			if d >= ctx.max {
				[Tree.Inline.Text(t)]
			} else if email {
				[Tree.Inline.Link({ dest: "mailto:${t}", title: "", content: [Tree.Inline.Text(t)], auto: Email })]
			} else {
				[Tree.Inline.Link({ dest: t, title: "", content: [Tree.Inline.Text(t)], auto: Angle })]
			}
		}
		Delim(x) => [Tree.Inline.Text(str(Inline.sub(pc, x.s, x.e).bytes))]
		Bracket(b) => [Tree.Inline.Text(str(Inline.sub(pc, b.at, b.at + if (b.image) 2 else 1).bytes))]
	}

## Adjacent `Text` become one `Text` (BM1).
join : List(Tree.Inline) -> List(Tree.Inline)
join = |items| {
	var $out = []
	var $pending = Err({})
	for i in items {
		match i {
			Text(s) => {
				$pending =
					match $pending {
						Ok(p) => Ok(p.concat(s))
						Err(_) => Ok(s)
					}
			}
			_ => {
				match $pending {
					Ok(p) => {
						$out = $out.append(Tree.Inline.Text(p))
					}
					Err(_) => {}
				}
				$pending = Err({})
				$out = $out.append(i)
			}
		}
	}
	match $pending {
		Ok(p) => $out.append(Tree.Inline.Text(p))
		Err(_) => $out
	}
}
