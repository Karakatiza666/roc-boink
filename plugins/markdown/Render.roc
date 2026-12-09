## The renderer: blocks to `.boink` markup, in the HTML of the CommonMark spec's examples
## (one block per line, `<p>` left out in a tight list). Each written tag has an anchor at
## the block's source; copied text goes in runs (Out).
import Block exposing [Node, Seg]
import Out exposing [Piece, W]

Render :: [].{

	## `holes`: boink's `{e}` and block lines are on. `soft`: the text of a soft line break.
	Opts : { holes : Bool, soft : Str }

	## The markup of the blocks of `src`. boink's markup has one root element, so the
	## blocks go in an `<article>`; a `<script>` block of the top level goes before it, as
	## boink wants scripts at the top level of the file.
	doc : List(U8), List(Node), Opts -> W
	doc = |src, nodes, opts| {
		scripts = nodes.keep_if(|n| is_script(src, n))
		body = nodes.drop_if(|n| is_script(src, n))
		at = (body.first() |> Try.map_ok(|n| n.at)) ?? 0
		blocks(Out.empty, src, scripts, opts, Bool.False)
			|> Out.cr
			|> Out.put_at("<article>", at)
			|> Out.cr
			|> blocks(src, body, opts, Bool.False)
			|> Out.cr
			|> Out.put("</article>")
			|> Out.cr
	}
}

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

blocks : W, List(U8), List(Node), Render.Opts, Bool -> W
blocks = |w, src, nodes, opts, tight| nodes.fold(w, |acc, n| block(acc, src, n, opts, tight))

block : W, List(U8), Node, Render.Opts, Bool -> W
block = |w, src, n, opts, tight|
	match n.kind {
		Para(segs) =>
			if tight {
				inlines(w, src, segs, opts)
			} else {
				Out.cr(w) |> Out.put_at("<p>", n.at) |> inlines(src, segs, opts) |> Out.put("</p>") |> Out.cr
			}
		Heading(level, segs) => {
			h = level.to_str()
			Out.cr(w) |> Out.put_at("<h${h}>", n.at) |> inlines(src, segs, opts) |> Out.put("</h${h}>") |> Out.cr
		}
		Rule => Out.cr(w) |> Out.put_at("<hr />", n.at) |> Out.cr
		Code(info, segs) => {
			lang = info_word(src, info)
			open = if (lang.bytes.is_empty()) "<pre><code>" else "<pre><code class=\"language-"
			w1 = Out.cr(w) |> Out.put_at(open, n.at)
			w2 = if (lang.bytes.is_empty()) w1 else Out.all(w1, lang, Text) |> Out.put("\">")
			segs.fold(w2, |acc, s| Out.all(acc, seg_piece(src, s), Text) |> Out.put("\n")) |> Out.put("</code></pre>") |> Out.cr
		}
		Html(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, seg_piece(src, s), Verbatim) |> Out.put("\n"))
		Line(segs) => segs.fold(Out.cr(w), |acc, s| Out.all(acc, seg_piece(src, s), Verbatim) |> Out.put("\n"))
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

item : W, List(U8), Node, Render.Opts, Bool -> W
item = |w, src, n, opts, tight|
	match n.kind {
		Item(kids) => Out.cr(w) |> Out.put_at("<li>", n.at) |> blocks(src, kids, opts, tight) |> Out.put("</li>") |> Out.cr
		_ => block(w, src, n, opts, tight)
	}

## The text of a paragraph or heading: its lines, the last one without its final white
## space.
inlines : W, List(U8), List(Seg), Render.Opts -> W
inlines = |w, src, segs, _opts| {
	pc = segs_piece(src, segs)
	Out.all(w, pc, Text)
}

## The first word of a code block's info string (the language).
info_word : List(U8), Seg -> Piece
info_word = |src, info| {
	p = seg_piece(src, info)
	n = p.bytes.find_first_index(|b| b == ' ' or b == '\t') ?? p.bytes.len()
	{ bytes: p.bytes.take_first(n), pos: p.pos.take_first(n) }
}

## A piece of one line: its pad as written spaces, then its bytes.
seg_piece : List(U8), Seg -> Piece
seg_piece = |src, s| {
	pad = List.repeat(' ', s.pad)
	{
		bytes: pad.concat(src.sublist({ start: s.at, len: s.len })),
		pos: List.repeat(Out.gen, s.pad).concat(range(s.at, s.len)),
	}
}

## The lines of a paragraph, joined by written line ends, without final white space.
segs_piece : List(U8), List(Seg) -> Piece
segs_piece = |src, segs| {
	joined =
		segs.fold_with_index(
			{ bytes: [], pos: [] },
			|acc, s, i| {
				p = seg_piece(src, s)
				if i == 0 {
					p
				} else {
					{ bytes: acc.bytes.append('\n').concat(p.bytes), pos: acc.pos.append(Out.gen).concat(p.pos) }
				}
			},
		)
	var $n = joined.bytes.len()
	while $n > 0 and is_ws(joined.bytes.get($n - 1) ?? 0) {
		$n = $n - 1
	}
	{ bytes: joined.bytes.take_first($n), pos: joined.pos.take_first($n) }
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
