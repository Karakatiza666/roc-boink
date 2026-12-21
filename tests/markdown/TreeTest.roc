## The rules of `Tree` (BM1 to BM7) through `Md.parse`: text, soft breaks, references, code
## blocks, tables, heading ids, depth and UTF-8; and the JSON round trip of the derived methods.
import md.Md

TreeTest :: [].{

	## `Md.parse` with the default options (tables, autolinks and ids on).
	parse : Str -> List(Md.Block)
	parse = |s| Md.parse(s, Md.default)

	## `Md.parse` with the default options and `max_depth`.
	deep : Str, U64 -> List(Md.Block)
	deep = |s, n| Md.parse(s, { ..Md.default, max_depth: n })

	tx : Str -> Md.Inline
	tx = |s| Md.Inline.Text(s)

	para : List(Md.Inline) -> Md.Block
	para = |items| Md.Block.Para(items)
}

# BM1: text pieces next to each other are one Text (delimiters and brackets that make no
# markup, entities, escapes).
expect TreeTest.parse("1 * 2 * 3\n") == [TreeTest.para([TreeTest.tx("1 * 2 * 3")])]
expect TreeTest.parse("a &amp; b \\* c [x] ![y\n") == [TreeTest.para([TreeTest.tx("a & b * c [x] ![y")])]
expect TreeTest.parse("a _b_ c\n") == [TreeTest.para([TreeTest.tx("a "), Md.Inline.Emph([TreeTest.tx("b")]), TreeTest.tx(" c")])]

# BM1: a Soft stays a Soft, a Hard is a Hard.
expect TreeTest.parse("a\nb\n") == [TreeTest.para([TreeTest.tx("a"), Md.Inline.Soft, TreeTest.tx("b")])]
expect TreeTest.parse("a\\\nb\n") == [TreeTest.para([TreeTest.tx("a"), Md.Inline.Hard, TreeTest.tx("b")])]

# Every inline kind of a paragraph.
expect
	TreeTest.parse("`c` **s** [l](/u \"t\") ![i](/p) <b>\n")
		== [
			TreeTest.para([
				Md.Inline.Code("c"),
				TreeTest.tx(" "),
				Md.Inline.Strong([TreeTest.tx("s")]),
				TreeTest.tx(" "),
				Md.Inline.Link({ dest: "/u", title: "t", content: [TreeTest.tx("l")], auto: No }),
				TreeTest.tx(" "),
				Md.Inline.Image({ src: "/p", title: "", alt: "i" }),
				TreeTest.tx(" "),
				Md.Inline.Html("<b>"),
			]),
		]

# An angle autolink and an email autolink.
expect
	TreeTest.parse("<http://a.b/c> <x@y.zz>\n")
		== [
			TreeTest.para([
				Md.Inline.Link({ dest: "http://a.b/c", title: "", content: [TreeTest.tx("http://a.b/c")], auto: Angle }),
				TreeTest.tx(" "),
				Md.Inline.Link({ dest: "mailto:x@y.zz", title: "", content: [TreeTest.tx("x@y.zz")], auto: Email }),
			]),
		]

# BM2: a reference definition is resolved and removed; a paragraph of definitions only is dropped.
expect
	TreeTest.parse("[a]: /x \"T\"\n\n[a] and [b]\n")
		== [TreeTest.para([Md.Inline.Link({ dest: "/x", title: "T", content: [TreeTest.tx("a")], auto: No }), TreeTest.tx(" and [b]")])]

# BM2: the first definition of a label wins, also over one in a quote, and a definition after its use counts.
expect
	TreeTest.parse("[a]\n\n[a]: /one\n[a]: /two\n\n> [a]: /three\n")
		== [TreeTest.para([Md.Inline.Link({ dest: "/one", title: "", content: [TreeTest.tx("a")], auto: No })]), Md.Block.Quote([])]

# BM2: a definition inside a quote works for a paragraph outside it.
expect
	TreeTest.parse("> [a]: /q\n\n[a]\n")
		== [Md.Block.Quote([]), TreeTest.para([Md.Inline.Link({ dest: "/q", title: "", content: [TreeTest.tx("a")], auto: No })])]

# BM2: the text after the definitions stays.
expect TreeTest.parse("[a]: /x\nrest\n") == [TreeTest.para([TreeTest.tx("rest")])]

# BM3: the info string is the whole string, decoded; the text is the lines joined by a line end.
expect TreeTest.parse("```rust &amp; x\nfn a()\n\nb\n```\n") == [Md.Block.Code({ info: "rust & x", text: "fn a()\n\nb" })]
expect TreeTest.parse("    a\n     b\n") == [Md.Block.Code({ info: "", text: "a\n b" })]
expect TreeTest.parse("```\n```\n") == [Md.Block.Code({ info: "", text: "" })]

# Rule, heading, HTML block, quote, lists.
expect
	TreeTest.parse("---\n\n<div>\nx\n</div>\n\n> q\n\n3. a\n4. b\n\n- c\n")
		== [
			Md.Block.Rule,
			Md.Block.Html("<div>\nx\n</div>"),
			Md.Block.Quote([TreeTest.para([TreeTest.tx("q")])]),
			Md.Block.List({ ordered: Bool.True, start: 3, tight: Bool.True, items: [[TreeTest.para([TreeTest.tx("a")])], [TreeTest.para([TreeTest.tx("b")])]] }),
			Md.Block.List({ ordered: Bool.False, start: 1, tight: Bool.True, items: [[TreeTest.para([TreeTest.tx("c")])]] }),
		]

# BM4: a table: alignments, `\|` as `|`, a short row gets empty cells, extra cells are dropped.
expect
	TreeTest.parse("| a | b |\n|---|:-:|\n| 1 \\| 2 | 3 | 4 |\n| 5 |\n")
		== [
			Md.Block.Table({
				aligns: [Plain, Center],
				head: [[TreeTest.tx("a")], [TreeTest.tx("b")]],
				rows: [[[TreeTest.tx("1 | 2")], [TreeTest.tx("3")]], [[TreeTest.tx("5")], []]],
			}),
		]
expect TreeTest.parse("a | b\n:-- | --:\n*x* | y\n") == [Md.Block.Table({ aligns: [Left, Right], head: [[TreeTest.tx("a")], [TreeTest.tx("b")]], rows: [[[Md.Inline.Emph([TreeTest.tx("x")])], [TreeTest.tx("y")]]] })]

# BM4: `\|` is `|` also in a code span of a cell (a code span keeps a backslash otherwise).
expect TreeTest.parse("| a |\n|---|\n| `x\\|y` |\n") == [Md.Block.Table({ aligns: [Plain], head: [[TreeTest.tx("a")]], rows: [[[Md.Inline.Code("x|y")]]] })]

# BM4: with tables off, the same text is a paragraph.
expect
	Md.parse("| a |\n|---|\n", { ..Md.default, tables: Bool.False })
		== [TreeTest.para([TreeTest.tx("| a |"), Md.Inline.Soft, TreeTest.tx("|---|")])]

# BM5: heading ids; a repeat gets -1, -2; an empty slug gets no id; the ids are in document order, also in a quote.
expect
	TreeTest.parse("# Hello World\n\n## Hello World\n\n> # Hello World\n\n# A *b*, c!\n\n# !!!\n")
		== [
			Md.Block.Heading({ level: 1, id: "hello-world", content: [TreeTest.tx("Hello World")] }),
			Md.Block.Heading({ level: 2, id: "hello-world-1", content: [TreeTest.tx("Hello World")] }),
			Md.Block.Quote([Md.Block.Heading({ level: 1, id: "hello-world-2", content: [TreeTest.tx("Hello World")] })]),
			Md.Block.Heading({ level: 1, id: "a-b-c", content: [TreeTest.tx("A "), Md.Inline.Emph([TreeTest.tx("b")]), TreeTest.tx(", c!")] }),
			Md.Block.Heading({ level: 1, id: "", content: [TreeTest.tx("!!!")] }),
		]

# BM5: ids off gives "", `{#id}` is not read.
expect
	Md.parse("# Hi {#x}\n", { ..Md.default, ids: Bool.False })
		== [Md.Block.Heading({ level: 1, id: "", content: [TreeTest.tx("Hi {#x}")] })]

expect Md.slug("Hello, World_1 -x") == "hello-world_1--x"
expect Md.plain([TreeTest.tx("a "), Md.Inline.Emph([TreeTest.tx("b")]), Md.Inline.Soft, Md.Inline.Code("c"), Md.Inline.Image({ src: "/p", title: "", alt: "d" }), Md.Inline.Html("<br>")]) == "a b cd"

# BM6: containers deeper than max_depth do not nest more; their blocks join the one at max_depth.
expect
	TreeTest.deep("> > > a\n", 2)
		== [Md.Block.Quote([Md.Block.Quote([TreeTest.para([TreeTest.tx("a")])])])]
expect TreeTest.deep("> > a\n", 0) == [TreeTest.para([TreeTest.tx("a")])]
expect
	TreeTest.deep("- a\n  - b\n    - c\n", 2)
		== [
			Md.Block.List({
				ordered: Bool.False,
				start: 1,
				tight: Bool.True,
				items: [
					[
						TreeTest.para([TreeTest.tx("a")]),
						Md.Block.List({ ordered: Bool.False, start: 1, tight: Bool.True, items: [[TreeTest.para([TreeTest.tx("b")]), TreeTest.para([TreeTest.tx("c")])]] }),
					],
				],
			}),
		]

# BM6: emphasis deeper than max_depth is lifted into the outer one, and its text joins.
expect
	TreeTest.deep("*a _b **c** b_ a*\n", 1)
		== [TreeTest.para([Md.Inline.Emph([TreeTest.tx("a b c b a")])])]
expect
	TreeTest.deep("*a _b **c** b_ a*\n", 3)
		== [TreeTest.para([Md.Inline.Emph([TreeTest.tx("a "), Md.Inline.Emph([TreeTest.tx("b "), Md.Inline.Strong([TreeTest.tx("c")]), TreeTest.tx(" b")]), TreeTest.tx(" a")])])]

# BM6: the default depth is 32 (not 2): the tree of 33 quotes has 32 quotes.
expect {
	var $bs = TreeTest.parse(Str.repeat("> ", 33).concat("a\n"))
	var $n = 0
	while $n < 40 {
		match $bs {
			[Quote(kids)] => {
				$bs = kids
				$n = $n + 1
			}
			_ => {
				break
			}
		}
	}
	$n == 32
}

# BM7: UTF-8 text, also next to markup, stays whole.
expect
	TreeTest.parse("héllo *wörld* 日本 😀\n")
		== [TreeTest.para([TreeTest.tx("héllo "), Md.Inline.Emph([TreeTest.tx("wörld")]), TreeTest.tx(" 日本 😀")])]
expect Md.slug("Ünï 日本") == "Ünï-日本"

# No text gives no blocks.
expect TreeTest.parse("") == []

# The derived methods: a text with every block and inline kind, nested 3 deep, goes to JSON and
# back to an equal value.
every : Str
every =
	Str.join_with(
		[
			"# Title *em* **strong** `code`",
			"",
			"Text with a [link](/u \"t\") and ![img](/p \"q\"), <b>html</b>,",
			"a soft break and a hard\\",
			"break, <http://a.b> and <x@y.zz>. [ref] and [gone].",
			"",
			"[ref]: /r",
			"",
			"---",
			"",
			"<div>block</div>",
			"",
			"```rust",
			"code",
			"```",
			"",
			"| a | b |",
			"|:-|-:|",
			"| *1* | [2](/2) |",
			"",
			"> q1",
			">",
			"> > q2",
			"> >",
			"> > > q3 *deep **deeper***",
			"> > >",
			"> > > - l1",
			"> > >   - l2",
			"> > >     1. l3 `x`",
			"",
			"- one",
			"- two",
			"",
			"  > in item",
		],
		"\n",
	)

expect {
	t = Md.parse(every, Md.default)
	json = Encoding.Json.to_str(t)
	back : Try(List(Md.Block), _)
	back = Encoding.Json.parse(json)
	t.len() == 8 and back == Ok(t) and json.contains("\"Table\"") and json.contains("\"Image\"") and json.contains("\"Soft\"")
}

# The derived `==` tells two different trees apart.
expect Md.parse("a\n", Md.default) != Md.parse("b\n", Md.default)
