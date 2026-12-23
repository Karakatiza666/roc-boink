## The renderer: blocks to `.boink` markup, in the HTML of the CommonMark spec's examples
## (one block per line, `<p>` left out in a tight list). Each written tag has an anchor at
## the block's source; copied text goes in runs (Out).
import md.Block exposing [Node, Seg]
import Front
import md.Hole
import md.Inline exposing [Inl]
import Out exposing [Piece, W]
import md.Slug
import md.Src

Render :: [].{

	## `holes`: boink's `{e}` and block lines are on. `soft`: the text of a soft line break.
	## `page`: the forms of a boink page (the front matter, the component default, heading
	## ids, tables); `Bool.False` gives the CommonMark spec's form, for its tests.
	Opts : { holes : Bool, soft : Str, page : Bool }

	## A renderer of the fenced code blocks of one language: from the text of a block it gives
	## `.boink` markup, or errors at a line and column of that text (1-based, in bytes).
	Fence : { lang : Str, draw : Str -> Try(Str, List({ line : U64, col : U64, title : Str, text : Str })) }

	## The markup of the blocks of `src`. boink's markup has one root element, so the
	## blocks go in an `<article>`; a `<script>` block of the top level goes before it, as
	## boink wants scripts at the top level of the file. With `page`, a file with no
	## normal script (a `<script>` without `public`) is a component with no bindable
	## props, and the fields of the front matter are `meta`, in the public script.
	doc : List(U8), List(Node), Front.Read, Opts, List(Fence) -> W
	doc = |src, nodes, front, opts, fences| {
		scripts = nodes.keep_if(|n| is_script(src, n))
		body = nodes.drop_if(|n| is_script(src, n))
		at = (body.first() |> Try.map_ok(|n| n.at)) ?? 0
		refs = Src.collect(src, nodes, Dict.empty())
		ids = if (opts.page) heading_ids(src, nodes, refs, opts.holes) else Dict.empty()
		ctx = { holes: opts.holes, soft: opts.soft, page: opts.page, refs, ids, fences }
		component = opts.page and !scripts.any(|n| !is_module(src, n))
		has_module = scripts.any(|n| is_module(src, n))
		w0 = if (component) Out.put(Out.empty, "<script lang=\"roc\" component>\nBinds : {}\n</script>\n") else Out.empty
		w1 =
			scripts.fold(
				w0,
				|acc, n|
					if front.found and is_module(src, n) {
						module_meta(acc, src, n, front)
					} else {
						block(acc, src, n, ctx, Bool.False)
					},
			)
		w2 = if (front.found and !has_module) Out.cr(w1) |> Out.put("<script public lang=\"roc\">\n") |> meta(front) |> Out.put("</script>\n") else w1
		w2
			|> Out.cr
			|> Out.put_at("<article>", at)
			|> Out.cr
			|> blocks(src, body, ctx, Bool.False)
			|> Out.cr
			|> Out.put("</article>")
			|> Out.cr
	}
}

## The lines of `meta`: its type, then its value. Each field is a line of its own with an
## anchor at its key, so boink's map (one run for each generated line) tells an error in a
## field at the line and column of that key in the `.md` file.
meta : W, Front.Read -> W
meta = |w, front| {
	fs = front.fields
	w1 = w |> Out.put_at("meta : {", 0) |> Out.put("\n")
	w2 = fs.fold(w1, |acc, f| acc |> Out.put_at("${f.key} : ${f.type},", f.at) |> Out.put("\n"))
	w3 = w2 |> Out.put_at("}\n", 0) |> Out.put_at("meta = {", 0) |> Out.put("\n")
	w4 = fs.fold(w3, |acc, f| acc |> Out.put_at("${Front.value(f)},", f.at) |> Out.put("\n"))
	Out.put_at(w4, "}\n", 0)
}

## The public script of the file, with `meta` first in it.
module_meta : W, List(U8), Node, Front.Read -> W
module_meta = |w, src, n, front|
	match n.kind {
		Html(segs) =>
			match segs {
				[first, .. as rest] => {
					p = Src.seg_piece(src, first)
					gt = (p.bytes.find_first_index(|b| b == '>') |> Try.map_ok(|i| i + 1)) ?? p.bytes.len()
					w1 = Out.cr(w) |> Out.piece(p, 0, gt, Verbatim) |> Out.put("\n") |> meta(front)
					w2 = if (gt < p.bytes.len()) Out.piece(w1, p, gt, p.bytes.len(), Verbatim) |> Out.put("\n") else w1
					rest.fold(w2, |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
				}
				[] => w
			}
		_ => w
	}

## A `<script>` block whose tag has the attribute `public`, or the old `module`.
is_module : List(U8), Node -> Bool
is_module = |src, n|
	match n.kind {
		Html(segs) =>
			match segs.first() {
				Ok(s) => {
					p = Src.seg_piece(src, s)
					gt = p.bytes.find_first_index(|b| b == '>') ?? p.bytes.len()
					p.bytes.take_first(gt).split_on(' ').any(|word| word == "public".to_utf8() or word == "module".to_utf8())
				}
				Err(_) => Bool.False
			}
		_ => Bool.False
	}

## The context of the blocks: the options, the link reference definitions of the document
## and the id of each heading (by its offset).
Ctx : { holes : Bool, soft : Str, page : Bool, refs : Inline.Refs, ids : Dict(U64, Str), fences : List(Render.Fence) }

# ---- heading ids ----

## The id of each heading of the document, by its offset. `{#id}` at the end of a heading
## sets it. Else the id is the slug of the heading's text (`slug`); a slug that an earlier
## heading or a `{#id}` has gets `-1`, `-2`, ... A heading with a hole in its text, or an
## empty slug, gets no id.
heading_ids : List(U8), List(Node), Inline.Refs, Bool -> Dict(U64, Str)
heading_ids = |src, nodes, refs, holes| {
	heads = headings(nodes)
	explicit = heads.keep_oks(|n| explicit_id(Src.segs_piece(src, head_segs(n))).1)
	var $used = Set.from_list(explicit)
	var $ids = Dict.empty()
	for n in heads {
		(text, ex) = explicit_id(Src.segs_piece(src, head_segs(n)))
		match ex {
			Ok(id) => {
				$ids = $ids.insert(n.at, id)
			}
			Err(_) => {
				parsed = Inline.parse(text, refs, holes)
				base = Slug.slug(Slug.text_of(text, parsed))
				if !has_hole(text, parsed) and !base.is_empty() {
					id = Slug.free($used, base)
					$used = $used.insert(id)
					$ids = $ids.insert(n.at, id)
				}
			}
		}
	}
	$ids
}

## The headings of the blocks, in document order.
headings : List(Node) -> List(Node)
headings = |nodes|
	nodes.fold(
		[],
		|acc, n|
			match n.kind {
				Heading(_, _) => acc.append(n)
				Quote(kids) | Item(kids) => acc.concat(headings(kids))
				Lst(_, _, _, items) => acc.concat(headings(items))
				_ => acc
			},
	)

head_segs : Node -> List(Seg)
head_segs = |n|
	match n.kind {
		Heading(_, segs) => segs
		_ => []
	}

## The text of a heading without a `{#id}` at its end, and that id: a letter, then letters,
## digits, `-` and `_`, after white space (or alone).
explicit_id : Piece -> (Piece, Try(Str, [No]))
explicit_id = |pc| {
	b = pc.bytes
	n = b.len()
	open = find_open(b)
	match open {
		Ok(p) if b.last() == Ok('}') => {
			name = b.sublist({ start: p + 2, len: n - p - 3 })
			ok_name =
				match name {
					[c, .. as rest] => is_alpha(c) and rest.all(|x| is_alpha(x) or (x >= '0' and x <= '9') or x == '-' or x == '_')
					[] => Bool.False
				}
			if ok_name and (p == 0 or is_ws(b.get(p - 1) ?? 0)) {
				var $e = p
				while $e > 0 and is_ws(b.get($e - 1) ?? 0) {
					$e = $e - 1
				}
				(Inline.sub(pc, 0, $e), Ok(Str.from_utf8_lossy(name)))
			} else {
				(pc, Err(No))
			}
		}
		_ => (pc, Err(No))
	}
}

## The offset of the last `{#` of the bytes.
find_open : List(U8) -> Try(U64, [No])
find_open = |b| {
	var $i = b.len()
	var $res = Err(No)
	while $i >= 2 {
		if b.get($i - 2) == Ok('{') and b.get($i - 1) == Ok('#') {
			$res = Ok($i - 2)
			break
		}
		$i = $i - 1
	}
	$res
}

is_alpha : U8 -> Bool
is_alpha = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z')

## A hole (or a `{` with no `}`) in the inlines.
has_hole : Piece, List(Inl) -> Bool
has_hole = |pc, items|
	items.any(
		|i|
			match i {
				Raw(s, _) => pc.bytes.get(s) == Ok('{')
				Unclosed(_) => Bool.True
				Emph(_, kids) | Strong(_, kids) => has_hole(pc, kids)
				Link(_, _, _, kids) | Image(_, _, _, kids) => has_hole(pc, kids)
				_ => Bool.False
			},
	)

# ---- tables ----

## A row of a table: a cell for each column (an empty one when the row has fewer cells).
row : W, List(U8), Seg, List(Block.Align), Str, Ctx -> W
row = |w, src, r, aligns, tag, ctx| {
	cs = Block.cells(src, r.at, r.at + r.len, ctx.holes)
	w1 = w |> Out.put_at("<tr>", r.at) |> Out.put("\n")
	w2 =
		aligns.fold_with_index(
			w1,
			|acc, a, i| {
				style =
					match a {
						Plain => ""
						Left => " style=\"text-align: left\""
						Center => " style=\"text-align: center\""
						Right => " style=\"text-align: right\""
					}
				match cs.get(i) {
					Ok(c) => acc |> Out.put_at("<${tag}${style}>", c.at) |> cell(Src.unpipe(Src.seg_piece(src, c)), ctx) |> Out.put("</${tag}>\n")
					Err(_) => acc |> Out.put("<${tag}${style}></${tag}>\n")
				}
			},
		)
	w2 |> Out.put("</tr>\n")
}

## The content of a cell. A block line (`{#if}`, `{:else}`, `{/if}`, `{@...}`) is not allowed
## in a cell: it is the error BLOCK LINE IN TABLE CELL at its `{`, and the cell has no content.
cell : W, Piece, Ctx -> W
cell = |w, pc, ctx| {
	list = Inline.parse(pc, ctx.refs, ctx.holes)
	match block_hole(pc, list) {
		Ok(at) =>
			Out.err(w, pc.pos.get(at) ?? Out.gen, "BLOCK LINE IN TABLE CELL", "A block line such as `{#if}`, `{:else}` or `{/if}` cannot be in a table cell. Use a hole `{...}` in the cell, or move the block out of the table.")

		Err(_) => inls(w, pc, list, ctx)
	}
}

## The offset of the first `{` of a block line in the inlines (a hole whose first byte is
## `#`, `:`, `/` or `@`; `{#` also gives an unclosed hole, as `#` starts a comment).
block_hole : Piece, List(Inl) -> Try(U64, [None])
block_hole = |pc, inls_|
	inls_.fold(
		Err(None),
		|acc, i| {
			at =
				match i {
					Raw(s, _) | Unclosed(s) => if (pc.bytes.get(s) == Ok('{') and Block.is_block_mark(pc.bytes.get(s + 1) ?? 0)) Ok(s) else Err(None)
					Emph(_, kids) | Strong(_, kids) => block_hole(pc, kids)
					Link(_, _, _, kids) | Image(_, _, _, kids) => block_hole(pc, kids)
					_ => Err(None)
				}
			match acc {
				Ok(_) => acc
				Err(_) => at
			}
		},
	)

## An HTML block that starts with `<script`.
is_script : List(U8), Node -> Bool
is_script = |src, n|
	match n.kind {
		Html(segs) =>
			match segs.first() {
				Ok(s) => src.sublist({ start: s.at, len: 7 }).map(|b| if (b >= 'A' and b <= 'Z') b + 32 else b) == "<script".to_utf8()
				Err(_) => Bool.False
			}
		_ => Bool.False
	}

blocks : W, List(U8), List(Node), Ctx, Bool -> W
blocks = |w, src, nodes, opts, tight| nodes.fold(w, |acc, n| block(acc, src, n, opts, tight))

block : W, List(U8), Node, Ctx, Bool -> W
block = |w, src, n, opts, tight|
	match n.kind {
		Para(segs) => {
			pc = Src.segs_piece(src, segs)
			(_, start) = Inline.defs(pc)
			text = Inline.sub(pc, start, pc.bytes.len())
			at = pc.pos.get(start) ?? n.at
			if text.bytes.is_empty() {
				w
			} else if tight {
				inlines(w, text, opts)
			} else {
				Out.cr(w) |> Out.put_at("<p>", at) |> inlines(text, opts) |> Out.put("</p>") |> Out.cr
			}
		}
		Heading(level, segs) => {
			h = level.to_str()
			pc = Src.segs_piece(src, segs)
			text = if (opts.page) explicit_id(pc).0 else pc
			open =
				match opts.ids.get(n.at) {
					Ok(id) => "<h${h} id=\"${id}\">"
					Err(_) => "<h${h}>"
				}
			Out.cr(w) |> Out.put_at(open, n.at) |> inlines(text, opts) |> Out.put("</h${h}>") |> Out.cr
		}
		Table(aligns, head, rows) => {
			w1 = Out.cr(w) |> Out.put_at("<table>", n.at) |> Out.put("\n<thead>\n") |> row(src, head, aligns, "th", opts) |> Out.put("</thead>\n")
			w2 = if (rows.is_empty()) w1 else rows.fold(Out.put(w1, "<tbody>\n"), |acc, r| row(acc, src, r, aligns, "td", opts)) |> Out.put("</tbody>\n")
			w2 |> Out.put("</table>") |> Out.cr
		}
		Rule => Out.cr(w) |> Out.put_at("<hr />", n.at) |> Out.cr
		Code(info, segs) => {
			lang = Src.info_word(src, info)
			match opts.fences.find_first(|f| f.lang.to_utf8() == lang.bytes) {
				Ok(f) => fenced(w, src, n, segs, f)
				Err(_) => code(w, src, n, lang, segs)
			}
		}
		Html(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
		Line(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
		Quote(kids) => Out.cr(w) |> Out.put_at("<blockquote>", n.at) |> Out.cr |> blocks(src, kids, opts, Bool.False) |> Out.cr |> Out.put("</blockquote>") |> Out.cr
		Lst(ordered, start, tight2, items) => {
			open =
				if !ordered {
					"<ul>"
				} else if start == 1 {
					"<ol>"
				} else {
					"<ol start=\"${start.to_str()}\">"
				}
			close = if (ordered) "</ol>" else "</ul>"
			w1 = Out.cr(w) |> Out.put_at(open, n.at) |> Out.cr
			items.fold(w1, |acc, i| item(acc, src, i, opts, tight2)) |> Out.put(close) |> Out.cr
		}
		Item(kids) => blocks(w, src, kids, opts, tight)
	}

## A code block as `<pre><code>`, with the class of its language.
code : W, List(U8), Node, Piece, List(Seg) -> W
code = |w, src, n, lang, segs| {
	open = if (lang.bytes.is_empty()) "<pre><code>" else "<pre><code class=\"language-"
	w1 = Out.cr(w) |> Out.put_at(open, n.at)
	w2 = if (lang.bytes.is_empty()) w1 else Out.all(w1, lang, Text) |> Out.put("\">")
	segs.fold(w2, |acc, s| Out.all(acc, Src.seg_piece(src, s), Text) |> Out.put("\n")) |> Out.put("</code></pre>") |> Out.cr
}

## A code block that a `Fence` draws. Its errors are at their places in the block.
fenced : W, List(U8), Node, List(Seg), Render.Fence -> W
fenced = |w, src, n, segs, f| {
	lines = segs.map(|s| Src.seg_piece(src, s))
	text = Str.join_with(lines.map(|p| Str.from_utf8_lossy(p.bytes)), "\n")
	match (f.draw)(text) {
		Ok(markup) => Out.cr(w) |> Out.put_at(markup, n.at) |> Out.cr
		Err(errs) =>
			errs.fold(
				w,
				|acc, e| {
					at = (lines.get(e.line - 1) |> Try.map_ok(|p| p.pos.get(e.col - 1) ?? (p.pos.first() ?? n.at))) ?? n.at
					Out.err(acc, at, e.title, e.text)
				},
			)
	}
}

item : W, List(U8), Node, Ctx, Bool -> W
item = |w, src, n, opts, tight|
	match n.kind {
		Item(kids) => Out.cr(w) |> Out.put_at("<li>", n.at) |> blocks(src, kids, opts, tight) |> Out.put("</li>") |> Out.cr
		_ => block(w, src, n, opts, tight)
	}

## The inlines of the text of a paragraph or heading.
inlines : W, Piece, Ctx -> W
inlines = |w, pc, ctx| inls(w, pc, Inline.parse(pc, ctx.refs, ctx.holes), ctx)

inls : W, Piece, List(Inl), Ctx -> W
inls = |w, pc, list, ctx| list.fold(w, |acc, i| inl(acc, pc, i, ctx))

inl : W, Piece, Inl, Ctx -> W
inl = |w, pc, i, ctx| {
	pos = |at| pc.pos.get(at) ?? Out.gen
	match i {
		Text(s, e) => Out.piece(w, pc, s, e, Text)
		Raw(s, e) => Out.piece(w, pc, s, e, Verbatim)
		Lit(at, bytes) => w |> Out.put_at("", pos(at)) |> Out.all({ bytes, pos: bytes.map(|_| Out.gen) }, Text)
		Unclosed(at) =>
			Out.piece(w, pc, at, at + 1, Text)
				|> Out.err(pos(at), "UNCLOSED HOLE", "This `{` starts a hole, but no `}` closes it in this paragraph. Write `\\{` for a brace in the text.")
		Code(c) => w |> Out.put_at("<code>", c.pos.first() ?? Out.gen) |> Out.all(c, Text) |> Out.put("</code>")
		Soft(_) => Out.put(w, ctx.soft)
		Hard(at) => w |> Out.put_at("<br />", pos(at)) |> Out.put("\n")
		Emph(at, kids) => w |> Out.put_at("<em>", pos(at)) |> inls(pc, kids, ctx) |> Out.put("</em>")
		Strong(at, kids) => w |> Out.put_at("<strong>", pos(at)) |> inls(pc, kids, ctx) |> Out.put("</strong>")
		Link(at, d, t, kids) =>
			w
				|> Out.put_at("<a href=\"", pos(at))
				|> href(d, ctx.holes)
				|> Out.put("\"")
				|> title_attr(t)
				|> Out.put(">")
				|> inls(pc, kids, ctx)
				|> Out.put("</a>")
		Image(at, d, t, kids) =>
			w
				|> Out.put_at("<img src=\"", pos(at))
				|> href(d, ctx.holes)
				|> Out.put("\" alt=\"")
				|> Out.all(Inline.plain(pc, kids), Text)
				|> Out.put("\"")
				|> title_attr(t)
				|> Out.put(" />")
		Auto(s, e, email) => {
			w1 = w |> Out.put_at("<a href=\"", pos(s - 1))
			w2 = if (email) Out.put(w1, "mailto:") else w1
			w2 |> Out.all(url(Inline.sub(pc, s, e)), Text) |> Out.put("\">") |> Out.piece(pc, s, e, Text) |> Out.put("</a>")
		}
		Delim(d) => Out.piece(w, pc, d.s, d.e, Text)
		Bracket(b) => Out.piece(w, pc, b.at, b.at + if (b.image) 2 else 1, Text)
	}
}

title_attr : W, Piece -> W
title_attr = |w, t| if (t.bytes.is_empty()) w else w |> Out.put(" title=\"") |> Out.all(t, Text) |> Out.put("\"")

## A destination: percent-encoded and escaped, and with holes on, each hole `{e}` in it
## copied as it is.
href : W, Piece, Bool -> W
href = |w, d, holes| {
	n = d.bytes.len()
	var $w = w
	var $s = 0
	var $i = 0
	while $i < n {
		if holes and d.bytes.get($i) == Ok('{') {
			match Hole.close(d.bytes, $i + 1, n) {
				Ok(c) => {
					$w = Out.all($w, url(Inline.sub(d, $s, $i)), Text) |> Out.piece(d, $i, c + 1, Verbatim)
					$i = c + 1
					$s = c + 1
				}
				Err(_) => {
					$i = $i + 1
				}
			}
		} else {
			$i = $i + 1
		}
	}
	Out.all($w, url(Inline.sub(d, $s, n)), Text)
}

## A destination with the bytes that a URL cannot hold percent-encoded (`%XX`); a `%`
## that starts a valid `%XX` stays.
url : Piece -> Piece
url = |d| {
	hex = |b| (b >= '0' and b <= '9') or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')
	digits = "0123456789ABCDEF".to_utf8()
	d.bytes.fold_with_index(
		{ bytes: [], pos: [] },
		|acc, b, i| {
			keep =
				(b >= 'a' and b <= 'z')
					or (b >= 'A' and b <= 'Z')
					or (b >= '0' and b <= '9')
					or ";/?:@&=+$,-_.!~*'()#".to_utf8().contains(b)
					or (b == '%' and hex(d.bytes.get(i + 1) ?? 0) and hex(d.bytes.get(i + 2) ?? 0))
			if keep {
				{ bytes: acc.bytes.append(b), pos: acc.pos.append(d.pos.get(i) ?? Out.gen) }
			} else {
				enc = ['%', digits.get((b // 16).to_u64()) ?? '0', digits.get((b % 16).to_u64()) ?? '0']
				{ bytes: acc.bytes.concat(enc), pos: acc.pos.concat([Out.gen, Out.gen, Out.gen]) }
			}
		},
	)
}

is_ws : U8 -> Bool
is_ws = |b| b == ' ' or b == '\t'
