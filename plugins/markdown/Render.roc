## The renderer: blocks to `.boink` markup, in the HTML of the CommonMark spec's examples
## (one block per line, `<p>` left out in a tight list). Each written tag has an anchor at
## the block's source; copied text goes in runs (Out).
import md.Block exposing [Node, Seg]
import Element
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
	## `els`: the elements that are components of the app, by name. `link`: the destination to
	## write for one of the text, or the text of an error. `highlight`: the tokens of a code
	## block, or the text of an error.
	Opts : {
		holes : Bool,
		soft : Str,
		page : Bool,
		els ?: Dict(Str, Element.Ready),
		link ?: Str -> Try(Str, Str),
		highlight ?: Code -> Try(List(Token), Str),
	}

	## A code block: the first word after its fence, the rest of that line, and its text with
	## no line end at its end.
	Code : { lang : Str, info : Str, text : Str }

	## A stretch of a code block. Its class is `tok-kind`; it has none when `kind` is `""`.
	Token : { kind : Str, text : Str }

	## `link` when the options have none.
	keep : Str -> Try(Str, Str)
	keep = |to| Ok(to)

	## `highlight` when the options have none.
	plain : Code -> Try(List(Token), Str)
	plain = |c| Ok([{ kind: "", text: c.text }])

	## A renderer of the fenced code blocks of one language: from the text of a block it gives
	## `.boink` markup, or errors at a line and column of that text (1-based, in bytes).
	Fence : { lang : Str, draw : Str -> Try(Str, List({ line : U64, col : U64, title : Str, text : Str })) }

	## The markup of the blocks of `src`. boink's markup has one root element, so the
	## blocks go in an `<article>`; a `<script>` block of the top level goes before it, as
	## boink wants scripts at the top level of the file. With `page`, a file with no
	## normal script (a `<script>` without `public`) is a component with no bindable
	## props, the fields of the front matter are `meta`, and the headings are `headings`,
	## both in the public script.
	doc : List(U8), List(Node), Front.Read, Opts, List(Fence) -> W
	doc = |src, nodes, front, opts, fences| {
		scripts = nodes.keep_if(|n| is_script(src, n))
		body = nodes.drop_if(|n| is_script(src, n))
		at = (body.first() |> Try.map_ok(|n| n.at)) ?? 0
		refs = Src.collect(src, nodes, Dict.empty())
		heads = if (opts.page) read_heads(src, nodes, refs, opts.holes) else []
		els = opts.?els ?? Dict.empty()
		ctx = {
			holes: opts.holes,
			soft: opts.soft,
			page: opts.page,
			refs,
			heads: Dict.from_list(heads.map(|h| (h.at, h))),
			fences,
			els,
			link: opts.?link ?? Render.keep,
			highlight: opts.?highlight ?? Render.plain,
		}
		# The `import` lines of the elements, each one once.
		lines = Set.from_list(els.values().fold([], |acc, e| acc.concat(e.uses))).to_list()
		uses = |w| lines.fold(w, |acc, l| Out.put(acc, "${l}\n"))
		public = |w| (if (front.found) meta(w, front) else w) |> headings(heads)
		component = opts.page and !scripts.any(|n| !is_module(src, n))
		has_module = scripts.any(|n| is_module(src, n))
		w0 = if (component) Out.put(Out.empty, "<script lang=\"roc\" component>\n") |> uses |> Out.put("Binds : {}\n</script>\n") else Out.empty
		w1 =
			scripts.fold(
				w0,
				|acc, n|
					if !opts.page or (els.is_empty() and !is_module(src, n)) {
						block(acc, src, n, ctx, Bool.False)
					} else if is_module(src, n) {
						script_with(acc, src, n, public)
					} else {
						script_with(acc, src, n, uses)
					},
			)
		w2 = if (opts.page and !has_module) Out.cr(w1) |> Out.put("<script public lang=\"roc\">\n") |> public |> Out.put("</script>\n") else w1
		(open, close) = el(ctx, "article", [], ("<article>", "</article>"))
		w2
			|> Out.cr
			|> Out.put_at(open, at)
			|> Out.cr
			|> blocks(src, body, ctx, Bool.False)
			|> Out.cr
			|> Out.put(close)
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

## The lines of `headings`: its type, then a line for each heading with an id.
headings : W, List(Head) -> W
headings = |w, heads| {
	w1 = Out.put(w, "headings : List({ level : U64, id : Str, text : Str })\n")
	listed = heads.drop_if(|h| h.id == "")
	if listed.is_empty() {
		Out.put(w1, "headings = []\n")
	} else {
		listed
			.fold(
				Out.put(w1, "headings = [\n"),
				|acc, h| acc |> Out.put_at("{ level: ${h.level.to_str()}, id: ${Front.str(h.id.to_utf8())}, text: ${Front.str(h.text.to_utf8())} },", h.at) |> Out.put("\n"),
			)
			|> Out.put("]\n")
	}
}

## A script of the file, with the lines that `first` writes first in it.
script_with : W, List(U8), Node, (W -> W) -> W
script_with = |w, src, n, first|
	match n.kind {
		Html(segs) =>
			match segs {
				[head, .. as rest] => {
					p = Src.seg_piece(src, head)
					gt = (p.bytes.find_first_index(|b| b == '>') |> Try.map_ok(|i| i + 1)) ?? p.bytes.len()
					w1 = Out.cr(w) |> Out.piece(p, 0, gt, Verbatim) |> Out.put("\n") |> first
					w2 = if (gt < p.bytes.len()) Out.piece(w1, p, gt, p.bytes.len(), Verbatim) |> Out.put("\n") else w1
					rest.fold(w2, |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
				}
				[] => w
			}
		_ => w
	}

## A `<script>` block whose tag has the attribute `public`.
is_module : List(U8), Node -> Bool
is_module = |src, n|
	match n.kind {
		Html(segs) =>
			match segs.first() {
				Ok(s) => {
					p = Src.seg_piece(src, s)
					gt = p.bytes.find_first_index(|b| b == '>') ?? p.bytes.len()
					p.bytes.take_first(gt).split_on(' ').any(|word| word == "public".to_utf8())
				}
				Err(_) => Bool.False
			}
		_ => Bool.False
	}

## The context of the blocks: the options, the link reference definitions of the document
## and its headings (by their offset).
Ctx : {
	holes : Bool,
	soft : Str,
	page : Bool,
	refs : Inline.Refs,
	heads : Dict(U64, Head),
	fences : List(Render.Fence),
	els : Dict(Str, Element.Ready),
	link : Str -> Try(Str, Str),
	highlight : Render.Code -> Try(List(Render.Token), Str),
}

## The text before and after the content of the element `name`: of its component, or `own`,
## the plugin's own tags.
el : Ctx, Str, List((Str, Element.Value)), (Str, Str) -> (Str, Str)
el = |ctx, name, vals, own|
	match ctx.els.get(name) {
		Ok(ready) => Element.expand(ready, vals)
		Err(_) => own
	}

# ---- headings ----

## A heading: its offset, its id (`""` for none) and its text without markup and holes.
Head : { at : U64, level : U64, id : Str, text : Str }

## The headings of the document. `{#id}` at the end of a heading sets its id. Else the id is
## the slug of the heading's text (`slug`); a slug that an earlier heading or a `{#id}` has
## gets `-1`, `-2`, ... A heading with a hole in its text, or an empty slug, gets no id.
read_heads : List(U8), List(Node), Inline.Refs, Bool -> List(Head)
read_heads = |src, nodes, refs, holes| {
	found = head_nodes(nodes)
	explicit = found.keep_oks(|n| explicit_id(Src.segs_piece(src, head_segs(n))).1)
	var $used = Set.from_list(explicit)
	var $out = []
	for n in found {
		(pc, ex) = explicit_id(Src.segs_piece(src, head_segs(n)))
		parsed = Inline.parse(pc, refs, holes)
		bytes = Slug.text_of(pc, parsed)
		id =
			match ex {
				Ok(set) => set
				Err(_) => {
					base = Slug.slug(bytes)
					if (has_hole(pc, parsed) or base.is_empty()) "" else Slug.free($used, base)
				}
			}
		$used = if (id == "") $used else $used.insert(id)
		$out = $out.append({ at: n.at, level: head_level(n), id, text: Str.from_utf8_lossy(bytes).trim() })
	}
	$out
}

## The headings of the blocks, in document order.
head_nodes : List(Node) -> List(Node)
head_nodes = |nodes|
	nodes.fold(
		[],
		|acc, n|
			match n.kind {
				Heading(_, _) => acc.append(n)
				Quote(kids) | Item(kids) => acc.concat(head_nodes(kids))
				Lst(_, _, _, items) => acc.concat(head_nodes(items))
				_ => acc
			},
	)

head_level : Node -> U64
head_level = |n|
	match n.kind {
		Heading(level, _) => level
		_ => 0
	}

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
				align =
					match a {
						Plain => ""
						Left => "left"
						Center => "center"
						Right => "right"
					}
				style = if (align == "") "" else " style=\"text-align: ${align}\""
				(open, close) = el(ctx, tag, [("align", Element.str(align))], ("<${tag}${style}>", "</${tag}>"))
				match cs.get(i) {
					Ok(c) => acc |> Out.put_at(open, c.at) |> cell(Src.unpipe(Src.seg_piece(src, c)), ctx) |> Out.put("${close}\n")
					Err(_) => acc |> Out.put("${open}${close}\n")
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
				(open, close) = el(opts, "p", [], ("<p>", "</p>"))
				Out.cr(w) |> Out.put_at(open, at) |> inlines(text, opts) |> Out.put(close) |> Out.cr
			}
		}
		Heading(level, segs) => {
			h = level.to_str()
			pc = Src.segs_piece(src, segs)
			text = if (opts.page) explicit_id(pc).0 else pc
			head = opts.heads.get(n.at) ?? { at: n.at, level, id: "", text: "" }
			id = if (head.id == "") "" else " id=\"${head.id}\""
			vals = [("level", Element.num(level)), ("id", Element.str(head.id)), ("text", Element.str(head.text))]
			(open, close) = el(opts, "h${h}", vals, ("<h${h}${id}>", "</h${h}>"))
			Out.cr(w) |> Out.put_at(open, n.at) |> inlines(text, opts) |> Out.put(close) |> Out.cr
		}
		Table(aligns, head, rows) => {
			(open, close) = el(opts, "table", [("columns", Element.num(aligns.len()))], ("<table>", "</table>"))
			w1 = Out.cr(w) |> Out.put_at(open, n.at) |> Out.put("\n<thead>\n") |> row(src, head, aligns, "th", opts) |> Out.put("</thead>\n")
			w2 = if (rows.is_empty()) w1 else rows.fold(Out.put(w1, "<tbody>\n"), |acc, r| row(acc, src, r, aligns, "td", opts)) |> Out.put("</tbody>\n")
			w2 |> Out.put(close) |> Out.cr
		}
		Rule => {
			(open, close) = el(opts, "hr", [], ("<hr />", ""))
			Out.cr(w) |> Out.put_at(open, n.at) |> Out.put(close) |> Out.cr
		}
		Code(info, segs) => {
			lang = Src.info_word(src, info)
			match opts.fences.find_first(|f| f.lang.to_utf8() == lang.bytes) {
				Ok(f) => fenced(w, src, n, segs, f)
				Err(_) => code(w, src, n, lang, info, segs, opts)
			}
		}
		Html(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
		Line(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, Src.seg_piece(src, s), Verbatim) |> Out.put("\n"))
		Quote(kids) => {
			(kind, rest) = if (opts.els.contains("blockquote")) alert(src, kids) else ("", kids)
			(open, close) = el(opts, "blockquote", [("kind", Element.str(kind))], ("<blockquote>", "</blockquote>"))
			Out.cr(w) |> Out.put_at(open, n.at) |> Out.cr |> blocks(src, rest, opts, Bool.False) |> Out.cr |> Out.put(close) |> Out.cr
		}
		Lst(ordered, start, tight2, items) => {
			(open, close) =
				if !ordered {
					el(opts, "ul", [], ("<ul>", "</ul>"))
				} else {
					own = if (start == 1) "<ol>" else "<ol start=\"${start.to_str()}\">"
					el(opts, "ol", [("start", Element.num(start))], (own, "</ol>"))
				}
			w1 = Out.cr(w) |> Out.put_at(open, n.at) |> Out.cr
			items.fold(w1, |acc, i| item(acc, src, i, opts, tight2)) |> Out.put(close) |> Out.cr
		}
		Item(kids) => blocks(w, src, kids, opts, tight)
	}

## The kind of a quote whose first line is `[!NOTE]` or another of GitHub's alerts, and its
## blocks without that line. The kind of another quote is `""`.
alert : List(U8), List(Node) -> (Str, List(Node))
alert = |src, kids|
	match kids {
		[first, .. as rest] =>
			match first.kind {
				Para([line, .. as more]) => {
					word = Str.from_utf8_lossy(Src.seg_piece(src, line).bytes).trim().with_ascii_lowercased()
					match ["note", "tip", "important", "warning", "caution"].find_first(|k| word == "[!${k}]") {
						Ok(kind) => (kind, if (more.is_empty()) rest else [{ ..first, kind: Para(more) }].concat(rest))
						Err(_) => ("", kids)
					}
				}
				_ => ("", kids)
			}
		[] => ("", kids)
	}

## A code block as `<pre><code>`, with the class of its language, in the element
## `code_block`. The tokens of `highlight` are cut from the source, so the text keeps its map.
code : W, List(U8), Node, Piece, Seg, List(Seg), Ctx -> W
code = |w, src, n, lang, info, segs, ctx| {
	text =
		segs.fold_with_index(
			{ bytes: [], pos: [] },
			|acc, s, i| {
				p = Src.seg_piece(src, s)
				if i == 0 {
					p
				} else {
					{ bytes: acc.bytes.append('\n').concat(p.bytes), pos: acc.pos.append(Out.gen).concat(p.pos) }
				}
			},
		)
	block_ = { lang: Str.from_utf8_lossy(lang.bytes), info: Str.from_utf8_lossy(Src.info_rest(src, info).bytes), text: Str.from_utf8_lossy(text.bytes) }
	vals = [("lang", Element.str(block_.lang)), ("info", Element.str(block_.info)), ("text", Element.str(block_.text))]
	(open, close) = el(ctx, "code_block", vals, ("", ""))
	w1 = if (open == "") Out.cr(w) else Out.cr(w) |> Out.put_at(open, n.at)
	w2 =
		if lang.bytes.is_empty() {
			Out.put_at(w1, "<pre><code>", n.at)
		} else {
			w1 |> Out.put_at("<pre><code class=\"language-", n.at) |> Out.all(lang, Text) |> Out.put("\">")
		}
	w3 =
		match (ctx.highlight)(block_) {
			Err(msg) => Out.err(w2, n.at, "HIGHLIGHT", msg)
			Ok(tokens) =>
				if Str.join_with(tokens.map(|t| t.text), "") != block_.text {
					Out.err(w2, n.at, "HIGHLIGHT", "The tokens do not give the text of this block. Make them again.")
				} else {
					spans(tokens).fold(
						w2,
						|acc, t|
							if t.kind == "" {
								Out.piece(acc, text, t.s, t.e, Text)
							} else {
								acc |> Out.put("<span class=\"tok-${Element.markup(t.kind)}\">") |> Out.piece(text, t.s, t.e, Text) |> Out.put("</span>")
							},
					)
				}
		}
	(if (segs.is_empty()) w3 else Out.put(w3, "\n")) |> Out.put("</code></pre>") |> Out.put(close) |> Out.cr
}

## The tokens as byte ranges of the block's text, neighbours of one kind joined.
spans : List(Render.Token) -> List({ kind : Str, s : U64, e : U64 })
spans = |tokens| {
	var $out = []
	var $at = 0
	for t in tokens {
		e = $at + t.text.count_utf8_bytes()
		if e > $at {
			$out =
				match $out {
					[.. as init, last] if last.kind == t.kind => init.append({ ..last, e })
					_ => $out.append({ kind: t.kind, s: $at, e })
				}
		}
		$at = e
	}
	$out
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
		Item(kids) => {
			(open, close) = el(opts, "li", [], ("<li>", "</li>"))
			Out.cr(w) |> Out.put_at(open, n.at) |> blocks(src, kids, opts, tight) |> Out.put(close) |> Out.cr
		}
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
		Code(c) => {
			(open, close) = el(ctx, "code", [("text", Element.str(Str.from_utf8_lossy(c.bytes)))], ("<code>", "</code>"))
			w |> Out.put_at(open, c.pos.first() ?? Out.gen) |> Out.all(c, Text) |> Out.put(close)
		}
		Soft(_) => Out.put(w, ctx.soft)
		Hard(at) => w |> Out.put_at("<br />", pos(at)) |> Out.put("\n")
		Emph(at, kids) => w |> Out.put_at("<em>", pos(at)) |> inls(pc, kids, ctx) |> Out.put("</em>")
		Strong(at, kids) => w |> Out.put_at("<strong>", pos(at)) |> inls(pc, kids, ctx) |> Out.put("</strong>")
		Link(at, d, t, kids) => {
			to = linked(w, d, pos(at), ctx)
			if ctx.els.contains("a") {
				(open, close) = el(ctx, "a", [("href", to.value), ("title", Element.str(Str.from_utf8_lossy(t.bytes)))], ("", ""))
				to.w |> Out.put_at(open, pos(at)) |> inls(pc, kids, ctx) |> Out.put(close)
			} else {
				to.w
					|> Out.put_at("<a href=\"", pos(at))
					|> href(to.parts)
					|> Out.put("\"")
					|> title_attr(t)
					|> Out.put(">")
					|> inls(pc, kids, ctx)
					|> Out.put("</a>")
			}
		}
		Image(at, d, t, kids) => {
			to = linked(w, d, pos(at), ctx)
			alt = Inline.plain(pc, kids)
			if ctx.els.contains("img") {
				vals = [("src", to.value), ("alt", Element.str(Str.from_utf8_lossy(alt.bytes))), ("title", Element.str(Str.from_utf8_lossy(t.bytes)))]
				(open, close) = el(ctx, "img", vals, ("", ""))
				to.w |> Out.put_at(open, pos(at)) |> Out.put(close)
			} else {
				to.w
					|> Out.put_at("<img src=\"", pos(at))
					|> href(to.parts)
					|> Out.put("\" alt=\"")
					|> Out.all(alt, Text)
					|> Out.put("\"")
					|> title_attr(t)
					|> Out.put(" />")
			}
		}
		Auto(s, e, email) => {
			scheme = if (email) "mailto:" else ""
			to = url(Inline.sub(pc, s, e))
			if ctx.els.contains("a") {
				(open, close) = el(ctx, "a", [("href", Element.str("${scheme}${Str.from_utf8_lossy(to.bytes)}")), ("title", Element.str(""))], ("", ""))
				w |> Out.put_at(open, pos(s - 1)) |> Out.piece(pc, s, e, Text) |> Out.put(close)
			} else {
				w |> Out.put_at("<a href=\"${scheme}", pos(s - 1)) |> Out.all(to, Text) |> Out.put("\">") |> Out.piece(pc, s, e, Text) |> Out.put("</a>")
			}
		}
		Delim(d) => Out.piece(w, pc, d.s, d.e, Text)
		Bracket(b) => Out.piece(w, pc, b.at, b.at + if (b.image) 2 else 1, Text)
	}
}

title_attr : W, Piece -> W
title_attr = |w, t| if (t.bytes.is_empty()) w else w |> Out.put(" title=\"") |> Out.all(t, Text) |> Out.put("\"")

## A part of a destination: a percent-encoded text, or a hole `{e}` of the source.
To : [Url(Piece), Hole(Piece)]

## A destination after the option `link`: its parts, and its value for a component. A
## destination with a hole is not known here, so `link` does not get it. An error of `link`
## is at `at`.
linked : W, Piece, U64, Ctx -> { w : W, parts : List(To), value : Element.Value }
linked = |w, d, at, ctx| {
	raw = Str.from_utf8_lossy(d.bytes)
	own = to_parts(d, ctx.holes)
	has_e = own.any(
		|p|
			match p {
				Hole(_) => Bool.True
				Url(_) => Bool.False
			},
	)
	(w1, parts) =
		if has_e {
			(w, own)
		} else {
			match (ctx.link)(raw) {
				Ok(to) if to == raw => (w, own)
				Ok(to) => {
					b = to.to_utf8()
					(w, [Url(url({ bytes: b, pos: b.map(|_| Out.gen) }))])
				}
				Err(msg) => (Out.err(w, at, "LINK", msg), own)
			}
		}
	{ w: w1, parts, value: to_value(parts) }
}

## A destination as the value of a prop. An `{#if}` compares the text that the attribute gets.
## A hole has no value yet, so there it is its source, `{e}`: it equals no destination that is
## known, and not `""`. With a hole, the Roc is the hole's expression, or a string with the
## expression in it.
to_value : List(To) -> Element.Value
to_value = |parts| {
	text = |p| Str.from_utf8_lossy(p.bytes)
	raw = Str.join_with(
		parts.map(
			|p|
				match p {
					Url(u) => text(u)
					Hole(h) => text(h)
				},
		),
		"",
	)
	html = Str.join_with(
		parts.map(
			|p|
				match p {
					Url(u) => Element.markup(text(u))
					Hole(h) => text(h)
				},
		),
		"",
	)
	roc =
		match parts.keep_if(
			|p|
				match p {
					Url(u) => !u.bytes.is_empty()
					Hole(_) => Bool.True
				},
		) {
			[Hole(h)] => text(h).drop_prefix("{").drop_suffix("}")
			list =>
				"\"${
					Str.join_with(
						list.map(
							|p|
								match p {
									Url(u) => Front.str(u.bytes).drop_prefix("\"").drop_suffix("\"")
									Hole(h) => "$${text(h)}"
								},
						),
						"",
					)
				}\""
		}
	{ raw, html, roc }
}

## The parts of a destination; with holes on, each `{e}` in it is a hole.
to_parts : Piece, Bool -> List(To)
to_parts = |d, holes| {
	n = d.bytes.len()
	var $out = []
	var $s = 0
	var $i = 0
	while $i < n {
		if holes and d.bytes.get($i) == Ok('{') {
			match Hole.close(d.bytes, $i + 1, n) {
				Ok(c) => {
					$out = $out.append(Url(url(Inline.sub(d, $s, $i)))).append(Hole(Inline.sub(d, $i, c + 1)))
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
	$out.append(Url(url(Inline.sub(d, $s, n))))
}

## A destination in a quoted value: escaped, with each hole copied as it is.
href : W, List(To) -> W
href = |w, parts|
	parts.fold(
		w,
		|acc, p|
			match p {
				Url(u) => Out.all(acc, u, Text)
				Hole(h) => Out.all(acc, h, Verbatim)
			},
	)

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
