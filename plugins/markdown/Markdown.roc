## The markdown plugin (PL2): it claims `.md` files and gives boink `.boink` text, with a map
## from that text to the `.md` file: CommonMark 0.31.2 with boink's holes. `{e}` in text is a
## hole, `\{` a literal brace, and a line that starts with `{#`, `{:`, `{/` or `{@` is a
## boink block line.
import plugin.BoinkPlugin exposing [Anchor, Config, Diag, Env, Input, Output, Plugin, Run]
import md.Block
import Front
import Out
import Render

Markdown :: [].{

	## `holes`: boink's holes are on: `{e}` in text, in a link destination and in a tag, and
	## block lines (`Bool.False`: a plain document, every brace is text).
	Options : { holes : Bool }

	## A renderer of the fenced code blocks of one language (`Render.Fence`).
	Fence : Render.Fence

	plugin : Plugin(Options, Options)
	plugin = Markdown.plugin_with([])

	## The plugin with renderers for fenced code blocks, for a plugin that adds them
	## (plugins/markdown-mermaid). Other code blocks stay `<pre><code>`.
	plugin_with : List(Fence) -> Plugin(Options, Options)
	plugin_with = |fences| {
		name: "markdown",
		version: "0.1.0",
		configure: configure,
		transform: |opts, input| transform(fences, opts, input),
	}

	## Text as `.boink` markup: `< > & " { }` as entities.
	escape : Str -> Str
	escape = |text| Out.text(Out.all(Out.empty, { bytes: text.to_utf8(), pos: text.to_utf8().map(|_| Out.gen) }, Text))

	## The `.boink` text of a markdown text, its map (the runs of copied text and the anchors
	## of written text), and its errors.
	convert : Str, Render.Opts -> { text : Str, runs : List(Run), anchors : List(Anchor), diags : List(Diag) }
	convert = |text, opts| Markdown.convert_with(text, opts, [])

	## `convert` with renderers for fenced code blocks.
	convert_with : Str, Render.Opts, List(Fence) -> { text : Str, runs : List(Run), anchors : List(Anchor), diags : List(Diag) }
	convert_with = |text, opts, fences| {
		src = text.to_utf8()
		front = if (opts.page) Front.read(src) else { found: Bool.False, fields: [], end: 0, errs: [] }
		w = Render.doc(src, Block.parse(src, front.end, opts.holes, opts.page), front, opts, fences)
		starts = line_starts(src)
		runs = w.runs.map(
			|r| {
				(sl, sc) = place(starts, r.at)
				{ out_line: r.line.to_u32_wrap(), out_col: r.col.to_u32_wrap(), src_line: sl.to_u32_wrap(), src_col: sc.to_u32_wrap(), len: r.len.to_u32_wrap() }
			},
		)
		anchors = w.anchors.map(
			|x| {
				(sl, sc) = place(starts, x.at)
				{ out_line: x.line.to_u32_wrap(), out_col: x.col.to_u32_wrap(), src_line: sl.to_u32_wrap(), src_col: sc.to_u32_wrap() }
			},
		)
		diags = front.errs.concat(w.errs).map(
			|e| {
				(sl, sc) = place(starts, e.at)
				{ line: sl.to_u32_wrap(), col: sc.to_u32_wrap(), title: e.title, text: e.text }
			},
		)
		{ text: Out.text(w), runs, anchors, diags }
	}
}

configure : Markdown.Options, Env -> Try((Config, Markdown.Options), Str)
configure = |opts, _env| Ok(({ claims: [".md"], virtual: [] }, opts))

transform : List(Markdown.Fence), Markdown.Options, Input -> Try(Output, List(Diag))
transform = |fences, opts, input| {
	got = Markdown.convert_with(input.text, { holes: opts.holes, soft: " ", page: Bool.True }, fences)
	if (got.diags.is_empty()) Ok({ kind: Boink, text: got.text, runs: got.runs, anchors: got.anchors, deps: [] }) else Err(got.diags)
}

## The byte offset of the start of each line.
line_starts : List(U8) -> List(U64)
line_starts = |src| src.fold_with_index([0], |acc, b, i| if (b == '\n') acc.append(i + 1) else acc)

## The 1-based line and column (in bytes) of a byte offset.
place : List(U64), U64 -> (U64, U64)
place = |starts, at| {
	var $lo = 0
	var $hi = starts.len()
	# The last start at or before `at`: binary search in [lo, hi).
	while $hi - $lo > 1 {
		mid = ($lo + $hi) // 2
		if (starts.get(mid) ?? 0) <= at {
			$lo = mid
		} else {
			$hi = mid
		}
	}
	(($lo + 1), at - (starts.get($lo) ?? 0) + 1)
}

expect place(line_starts("ab\ncd\n".to_utf8()), 4) == (2, 2)
expect place(line_starts("ab".to_utf8()), 0) == (1, 1)
