## The markdown plugin (PL2): it claims `.md` files and gives boink `.boink` text, with a map
## from that text to the `.md` file: CommonMark 0.31.2 with boink's holes. `{e}` in text is a
## hole, `\{` a literal brace, and a line that starts with `{#`, `{:`, `{/` or `{@` is a
## boink block line.
import plugin.BoinkPlugin exposing [Anchor, Config, Diag, Env, Input, Output, Plugin, Run]
import md.Block
import Element as Component
import Front
import Out
import Render

Markdown :: [].{

	## `holes`: boink's holes are on: `{e}` in text, in a link destination and in a tag, and
	## block lines (`Bool.False`: a plain document, every brace is text).
	## `folder`: a directory of the app whose `.md` files are pages too, with its
	## subdirectories: with `"content"`, `content/web/getting-started.md` is the module
	## `WebGettingStarted`. The files beside the app file are pages with it and without it.
	## `elements`: components of the app for the elements of a page. `link`: the destination
	## to write for one of a page (a link or an image), or the text of the error LINK.
	## `highlight`: the tokens of a code block, or the text of the error HIGHLIGHT.
	Options : {
		holes : Bool,
		folder ?: Str,
		elements ?: Elements,
		link ?: Str -> Try(Str, Str),
		highlight ?: Code -> Try(List(Token), Str),
	}

	## A component: its module name and the text of its `.boink` file. `Static` copies its
	## markup into the page at build time; `Use` writes a use of it.
	Element : [Static(Str, Str), Use(Str, Str)]

	## The elements of a page that a component can draw.
	Elements : {
		article ?: Element,
		h1 ?: Element,
		h2 ?: Element,
		h3 ?: Element,
		h4 ?: Element,
		h5 ?: Element,
		h6 ?: Element,
		p ?: Element,
		blockquote ?: Element,
		hr ?: Element,
		ul ?: Element,
		ol ?: Element,
		li ?: Element,
		table ?: Element,
		th ?: Element,
		td ?: Element,
		a ?: Element,
		img ?: Element,
		code ?: Element,
		code_block ?: Element,
	}

	## A code block, for `highlight`: the first word after its fence, the rest of that line,
	## and its text with no line end at its end.
	Code : Render.Code

	## A stretch of a code block. It is a `<span class="tok-kind">`, or plain text when `kind`
	## is `""`. The texts of the tokens joined are the text of the block.
	Token : Render.Token

	## The options after `configure`.
	State : Render.Opts

	## A renderer of the fenced code blocks of one language (`Render.Fence`).
	Fence : Render.Fence

	plugin : Plugin(Options, State)
	plugin = Markdown.plugin_with([])

	## The plugin with renderers for fenced code blocks, for a plugin that adds them
	## (plugins/markdown-mermaid). Other code blocks stay `<pre><code>`.
	plugin_with : List(Fence) -> Plugin(Options, State)
	plugin_with = |fences| {
		name: "markdown",
		version: "0.1.0",
		configure: configure,
		transform: |st, input| transform(fences, st, input),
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

configure : Markdown.Options, Env -> Try((Config, Markdown.State), Str)
configure = |opts, _env| {
	es = opts.?elements ?? {}
	head = ["level", "id", "text"]
	# Each element: its component, the props that it gives, and whether it has content.
	table = [
		("article", es.?article, [], Bool.True),
		("h1", es.?h1, head, Bool.True),
		("h2", es.?h2, head, Bool.True),
		("h3", es.?h3, head, Bool.True),
		("h4", es.?h4, head, Bool.True),
		("h5", es.?h5, head, Bool.True),
		("h6", es.?h6, head, Bool.True),
		("p", es.?p, [], Bool.True),
		("blockquote", es.?blockquote, ["kind"], Bool.True),
		("hr", es.?hr, [], Bool.False),
		("ul", es.?ul, [], Bool.True),
		("ol", es.?ol, ["start"], Bool.True),
		("li", es.?li, [], Bool.True),
		("table", es.?table, ["columns"], Bool.True),
		("th", es.?th, ["align"], Bool.True),
		("td", es.?td, ["align"], Bool.True),
		("a", es.?a, ["href", "title"], Bool.True),
		("img", es.?img, ["src", "alt", "title"], Bool.False),
		("code", es.?code, ["text"], Bool.True),
		("code_block", es.?code_block, ["lang", "info", "text"], Bool.True),
	]
	var $els = Dict.empty()
	for (name, given, props, kids) in table {
		match given {
			Ok(of) => {
				$els = $els.insert(name, Component.read(of, name, props, kids)?)
			}
			Err(_) => {}
		}
	}
	st = {
		holes: opts.holes,
		soft: " ",
		page: Bool.True,
		els: $els,
		link: opts.?link ?? Render.keep,
		highlight: opts.?highlight ?? Render.plain,
	}
	folders =
		match opts.?folder {
			Ok(path) => [path]
			Err(_) => []
		}
	Ok(({ claims: [".md"], virtual: [], folders }, st))
}

transform : List(Markdown.Fence), Markdown.State, Input -> Try(Output, List(Diag))
transform = |fences, st, input| {
	got = Markdown.convert_with(input.text, st, fences)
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
