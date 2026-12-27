## The boink rules of the markdown plugin, with holes on (the default) and a soft line break
## as a space: the `<article>` root, the `<script>` blocks before it, the component default,
## the front matter, `headings`, block lines, and the map of the copied text; and the options
## `elements`, `link` and `highlight`.
import md.Markdown

Rules :: [].{

	## The `.boink` text of a markdown text, as the plugin gives it.
	boink : Str -> Str
	boink = |text| Markdown.convert(text, { holes: Bool.True, soft: " ", page: Bool.True }).text

	## The text of the root `<article>` and after it.
	article : Str -> Str
	article = |text| {
		out = Rules.boink(text)
		match out.split_first("<article>") {
			Ok(parts) => "<article>${parts.after}"
			Err(_) => out
		}
	}

	## The line, column and title of each error of the plugin.
	errors : Str -> List((U32, U32, Str))
	errors = |text| Markdown.convert(text, { holes: Bool.True, soft: " ", page: Bool.True }).diags.map(|d| (d.line, d.col, d.title))

	## The blocks of a page as the plugin gives them with these options, or its first error.
	made : Markdown.Options, Str -> Str
	made = |opts, text|
		match (Markdown.plugin.configure)(opts, { boink: "", schema: "html" }) {
			Ok((_, st)) => {
				got = Markdown.convert(text, st)
				match got.diags {
					[d, ..] => "${d.line.to_str()}:${d.col.to_str()} ${d.title}: ${d.text}"
					[] => (got.text.split_first("<article>\n") |> Try.map_ok(|x| x.after.drop_suffix("\n</article>\n"))) ?? got.text
				}
			}
			Err(msg) => "PLUGIN CONFIG: ${msg}"
		}
}

# The type line of `headings`.
heads : Str
heads = "headings : List({ level : U64, id : Str, text : Str })\n"

# A page with no instance script is a component with no bindable props.
expect Rules.boink("Hi\n") == "<script lang=\"roc\" component>\nBinds : {}\n</script>\n<script public lang=\"roc\">\n${heads}headings = []\n</script>\n<article>\n<p>Hi</p>\n</article>\n"

# The front matter is `meta`, a typed record in the public script.
expect
	Rules.boink("---\ntitle: Notes # a comment\ntags: [a, \"b c\"]\nn: 3\n---\n\nHi\n")
		== "<script lang=\"roc\" component>\nBinds : {}\n</script>\n<script public lang=\"roc\">\nmeta : {\ntitle : Str,\ntags : List(Str),\nn : I64,\n}\nmeta = {\ntitle: \"Notes\",\ntags: [\"a\", \"b c\"],\nn: 3,\n}\n${heads}headings = []\n</script>\n<article>\n<p>Hi</p>\n</article>\n"

# With a public script in the page, `meta` and `headings` go first in it; an instance script is kept.
expect
	Rules.boink("---\ndraft: true\n---\n<script lang=\"roc\">\nModel : {}\n</script>\n\n<script public lang=\"roc\">\nx = 1\n</script>\n")
		== "<script lang=\"roc\">\nModel : {}\n</script>\n<script public lang=\"roc\">\nmeta : {\ndraft : Bool,\n}\nmeta = {\ndraft: Bool.True,\n}\n${heads}headings = []\nx = 1\n</script>\n<article>\n</article>\n"

# A form that the front matter does not read is an error at its line and column.
expect Rules.errors("---\ntitle: Notes\nTags: x\nn: 0x1F\n---\n") == [(3, 1, "FRONT MATTER"), (4, 4, "FRONT MATTER")]

# No closing `---`: an error at line 1.
expect Rules.errors("---\ntitle: Notes\n") == [(1, 1, "FRONT MATTER")]

# Heading ids: the slug of the text (lower case, spaces as `-`, other ASCII punctuation left
# out); a slug used before gets `-1`, `-2`.
expect Rules.article("# Hello, World!\n\n## Hello World\n\n## Hello World\n") == "<article>\n<h1 id=\"hello-world\">Hello, World!</h1>\n<h2 id=\"hello-world-1\">Hello World</h2>\n<h2 id=\"hello-world-2\">Hello World</h2>\n</article>\n"

# `{#id}` sets an id, which a slug then avoids; a heading with a hole gets no id; the slug
# is of the text, without markup.
expect Rules.article("# Top\n\n# Start {#top}\n\n# Count {n}\n\n## The *b* `c` &amp; d\n") == "<article>\n<h1 id=\"top-1\">Top</h1>\n<h1 id=\"top\">Start</h1>\n<h1>Count {n}</h1>\n<h2 id=\"the-b-c--d\">The <em>b</em> <code>c</code> &amp; d</h2>\n</article>\n"

# `headings`: each heading with an id, as in its tag. One with no id is not in it, and the
# text of one with a hole and a `{#id}` leaves the hole out.
expect
	Rules.boink("# A \"q\"\n\n> ## A *q*\n\n## N {n} {#n}\n\n## {n}\n\n## !!!\n").contains(
		"${heads}headings = [\n{ level: 1, id: \"a-q\", text: \"A \\\"q\\\"\" },\n{ level: 2, id: \"a-q-1\", text: \"A q\" },\n{ level: 2, id: \"n\", text: \"N\" },\n]\n</script>",
	)

# A pipe table: alignment, inlines and holes in cells, an escaped pipe, a short row.
expect
	Rules.article("| A | B |\n|:--|--:|\n| *x* | {f(|v| v)} |\n| a \\| b |\n")
		== "<article>\n<table>\n<thead>\n<tr>\n<th style=\"text-align: left\">A</th>\n<th style=\"text-align: right\">B</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td style=\"text-align: left\"><em>x</em></td>\n<td style=\"text-align: right\">{f(|v| v)}</td>\n</tr>\n<tr>\n<td style=\"text-align: left\">a | b</td>\n<td style=\"text-align: right\"></td>\n</tr>\n</tbody>\n</table>\n</article>\n"

# The lines before the header row stay a paragraph; a blank line ends the table; a row
# with more cells drops the rest.
expect Rules.article("Intro\nA | B\n--|--\n1 | 2 | 3\n\nafter\n") == "<article>\n<p>Intro</p>\n<table>\n<thead>\n<tr>\n<th>A</th>\n<th>B</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>1</td>\n<td>2</td>\n</tr>\n</tbody>\n</table>\n<p>after</p>\n</article>\n"

# Not a table: the delimiter row has another number of cells; and in the spec's form.
expect Rules.article("A | B\n--|--|--\n") == "<article>\n<p>A | B --|--|--</p>\n</article>\n"
expect Markdown.convert("a|b\n-|-\n", { holes: Bool.True, soft: " ", page: Bool.False }).text == "<article>\n<p>a|b -|-</p>\n</article>\n"

# The blocks go in one root, `<article>`; a block line is copied and ends a paragraph.
expect Rules.article("{#if x}\nA b\n{:else}\nc\n{/if}\n") == "<article>\n{#if x}\n<p>A b</p>\n{:else}\n<p>c</p>\n{/if}\n</article>\n"

# Indented four columns, a block line is code; with holes off it is text.
expect Rules.article("    {#if x}\n") == "<article>\n<pre><code>&#123;#if x&#125;\n</code></pre>\n</article>\n"
expect Markdown.convert("{#if x}\n", { holes: Bool.False, soft: " ", page: Bool.False }).text == "<article>\n<p>&#123;#if x&#125;</p>\n</article>\n"

# A `<script>` block of the top level goes before the root: boink reads scripts there.
expect Rules.boink("# T\n\n<script lang=\"roc\">\nM : {}\n</script>\n") == "<script lang=\"roc\">\nM : {}\n</script>\n<script public lang=\"roc\">\n${heads}headings = [\n{ level: 1, id: \"t\", text: \"T\" },\n]\n</script>\n<article>\n<h1 id=\"t\">T</h1>\n</article>\n"

# A component tag with holes is an HTML block (type 7) and is copied as it is.
expect Rules.article("<Counter bind:count={count} />\n") == "<article>\n<Counter bind:count={count} />\n</article>\n"

# Copied text is in runs: `Hi` of line 1, column 3, at line 2, column 5 of the output.
expect Markdown.convert("# Hi\n", { holes: Bool.True, soft: " ", page: Bool.False }).runs == [{ out_line: 2, out_col: 5, src_line: 1, src_col: 3, len: 2 }]

# Inline HTML, also with holes in its tags, is copied; text around it is escaped.
expect Rules.article("Hi <b class={c}>x & y</b>\n") == "<article>\n<p>Hi <b class={c}>x &amp; y</b></p>\n</article>\n"

# A component tag in a paragraph is inline HTML.
expect Rules.article("Count: <Counter start={1} /> now\n") == "<article>\n<p>Count: <Counter start={1} /> now</p>\n</article>\n"

# Emphasis, links and code spans; the text of a code span is escaped for boink.
expect Rules.article("*a* **b** [c](/d \"e\") `{x}`\n") == "<article>\n<p><em>a</em> <strong>b</strong> <a href=\"/d\" title=\"e\">c</a> <code>&#123;x&#125;</code></p>\n</article>\n"

# A reference link; its definition gives no text.
expect Rules.article("[Boink][b]\n\n[b]: https://example.com\n") == "<article>\n<p><a href=\"https://example.com\">Boink</a></p>\n</article>\n"

# A hole in text is copied, with its braces balanced as boink's lexer balances them; `\{`
# is a literal brace.
expect Rules.article("Count: {f({ a: 1 })}, \\{not a hole}\n") == "<article>\n<p>Count: {f({ a: 1 })}, &#123;not a hole&#125;</p>\n</article>\n"

# A hole in a link destination is copied; an escaped brace there is percent-encoded.
expect Rules.article("[Item]({url}/x) [B](/\\{a})\n") == "<article>\n<p><a href=\"{url}/x\">Item</a> <a href=\"/%7Ba%7D\">B</a></p>\n</article>\n"

# A `{` that no `}` closes in its paragraph is an error at its line and column.
expect {
	got = Markdown.convert("# T\n\nA {b\n\nc}\n", { holes: Bool.True, soft: " ", page: Bool.False })
	got.diags.map(|d| (d.line, d.col, d.title)) == [(3, 3, "UNCLOSED HOLE")]
}

# Character references are decoded, then escaped for boink; a hard break is `<br />`.
expect Rules.article("&copy; &#123;&lt;\\\na  \nb\n") == "<article>\n<p>© &#123;&lt;<br />\na<br />\nb</p>\n</article>\n"

# The language of a code block, with an escape in it, is escaped for boink.
expect Rules.article("``` a\\{b\nx\n```\n") == "<article>\n<pre><code class=\"language-a&#123;b\">x\n</code></pre>\n</article>\n"

# The map: an anchor for each tag and escape that the plugin writes, and runs of copied text,
# broken at the escape.
expect {
	got = Markdown.convert("a & b\n", { holes: Bool.True, soft: " ", page: Bool.False })
	got.anchors
		== [
			{ out_line: 1, out_col: 1, src_line: 1, src_col: 1 },
			{ out_line: 2, out_col: 1, src_line: 1, src_col: 1 },
			{ out_line: 2, out_col: 6, src_line: 1, src_col: 3 },
		]
		and got.runs
			== [
				{ out_line: 2, out_col: 4, src_line: 1, src_col: 1, len: 2 },
				{ out_line: 2, out_col: 11, src_line: 1, src_col: 4, len: 2 },
			]
}

# ---- the options `elements`, `link` and `highlight` ----

# Each element as a static component whose markup shows its props.
expect {
	x = |text| Static("X", text)
	c = |tag, attrs_| x("<${tag}${attrs_}>{@render children()}</${tag}>")
	h = c("x-h", " l={level} i={id} t={text}")
	elements = {
		article: c("x-article", ""),
		h1: h,
		h2: h,
		h3: h,
		h4: h,
		h5: h,
		h6: h,
		p: c("x-p", ""),
		blockquote: c("x-q", " k={kind}"),
		hr: x("<x-hr />"),
		ul: c("x-ul", ""),
		ol: c("x-ol", " s={start}"),
		li: c("x-li", ""),
		table: c("x-table", " c={columns}"),
		th: c("x-th", " a={align}"),
		td: c("x-td", " a={align}"),
		a: c("x-a", " h={href} t={title}"),
		img: x("<x-img s={src} a={alt} t={title} />"),
		code: c("x-code", " t={text}"),
		code_block: c("x-pre", " l={lang} i={info} t={text}"),
	}
	cases = [
		("# A *b*\n", "<x-h l=\"1\" i=\"a-b\" t=\"A b\">A <em>b</em></x-h>"),
		("###### {n}\n", "<x-h l=\"6\" i=\"\" t=\"\">{n}</x-h>"),
		("a\n", "<x-p>a</x-p>"),
		("> [!Note]\n> a\n", "<x-q k=\"note\">\n<x-p>a</x-p>\n</x-q>"),
		("> [!NOTE] a\n", "<x-q k=\"\">\n<x-p>[!NOTE] a</x-p>\n</x-q>"),
		("---\n", "<x-hr />"),
		("- a\n", "<x-ul>\n<x-li>a</x-li>\n</x-ul>"),
		("3. a\n", "<x-ol s=\"3\">\n<x-li>a</x-li>\n</x-ol>"),
		("|a|b|\n|:-|-|\n|1|\n", "<x-table c=\"2\">\n<thead>\n<tr>\n<x-th a=\"left\">a</x-th>\n<x-th a=\"\">b</x-th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<x-td a=\"left\">1</x-td>\n<x-td a=\"\"></x-td>\n</tr>\n</tbody>\n</x-table>"),
		("[a](/b&c \"d\")\n", "<x-p><x-a h=\"/b&amp;c\" t=\"d\">a</x-a></x-p>"),
		("[a](/{b}/c)\n", "<x-p><x-a h=\"/{b}/c\" t=\"\">a</x-a></x-p>"),
		("<a@b.c>\n", "<x-p><x-a h=\"mailto:a@b.c\" t=\"\">a@b.c</x-a></x-p>"),
		("![a *b*](/c)\n", "<x-p><x-img s=\"/c\" a=\"a b\" t=\"\" /></x-p>"),
		("`{a}`\n", "<x-p><x-code t=\"&#123;a&#125;\">&#123;a&#125;</x-code></x-p>"),
		("```roc app.roc x\na\n\n```\n", "<x-pre l=\"roc\" i=\"app.roc x\" t=\"a\n\"><pre><code class=\"language-roc\">a\n\n</code></pre></x-pre>"),
	]
	bad = cases.keep_if(|(text, want)| !Rules.made({ holes: Bool.True, elements }, "a\n\n${text}").ends_with("<x-article>\n<x-p>a</x-p>\n${want}\n</x-article>\n"))
	if !bad.is_empty() {
		dbg bad
	}
	bad.is_empty()
}

# `Use`: a component use with the props that the component names, as Roc values, and its
# import in the script of the page.
expect {
	use = |name, props| Use(name, "<script lang=\"roc\" component>\nProps : { ${props} }\n</script>\n<p>{@render children()}</p>\n")
	opts : Markdown.Options
	opts = { holes: Bool.True, elements: { h2: use("H2", "text : Str, level : U64"), a: use("Link", "href : Str") } }
	st = (Markdown.plugin.configure)(opts, { boink: "", schema: "html" }) |> Try.map_ok(|(_, x)| x)
	Rules.made(opts, "## A \"\\{\"\n\n[a]({b}/$c) [d]({e})\n") == "<H2 level={2} text={\"A \\\"{\\\"\"}>A &quot;&#123;&quot;</H2>\n<p><Link href={\"$${"{b}"}/\\$c\"}>a</Link> <Link href={e}>d</Link></p>"
		and st.map_ok(|x| Markdown.convert("<script lang=\"roc\">\nM : {}\n</script>\n", x).text.starts_with("<script lang=\"roc\">\nimport H2\nimport Link\nM : {}\n")) == Ok(Bool.True)
}

# With no element, `[!NOTE]` is text.
expect Rules.article("> [!NOTE]\n> a\n") == "<article>\n<blockquote>\n<p>[!NOTE] a</p>\n</blockquote>\n</article>\n"

# `link`: another destination, an error at the link, and no call for a hole or an autolink.
expect {
	link = |to| if (to.starts_with("/")) Ok("/base${to}") else Err("No page `${to}`.")
	Rules.made({ holes: Bool.True, link }, "[a](/b) ![c](/d) [e]({f}) <http://g>\n") == "<p><a href=\"/base/b\">a</a> <img src=\"/base/d\" alt=\"c\" /> <a href=\"{f}\">e</a> <a href=\"http://g\">http://g</a></p>"
		and Rules.made({ holes: Bool.True, link }, "a\n\nb [c](d)\n") == "3:3 LINK: No page `d`."
}

# An `{#if}` of a static element sees the destination that the attribute gets: after `link`,
# percent-encoded, for a link, a reference link, an image and an autolink. A hole is not known,
# so it is not `""`.
expect {
	link = |to| if (to == "/gone" or to == "/{x}") Ok("") else if (to == "/old") Ok("/new page") else Ok(to)
	of = |prop, props| Static("X", "<script lang=\"roc\" component>\nProps : { ${prop} : Str }\n</script>\n{#if ${prop} == \"\"}<i>${props}</i>{:else if ${prop} == \"/new%20page\"}<b>${props}</b>{:else}<u t={${prop}}>${props}</u>{/if}\n")
	opts : Markdown.Options
	opts = { holes: Bool.True, link, elements: { a: of("href", "{@render children()}"), img: of("src", "") } }
	cases = [
		("[a](/gone)", "<i>a</i>"),
		("[a](/old)", "<b>a</b>"),
		("[a](/b)", "<u t=\"/b\">a</u>"),
		("[a]()", "<i>a</i>"),
		("[a][r]\n\n[r]: /gone", "<i>a</i>"),
		("[r]\n\n[r]: /old", "<b>r</b>"),
		("![a](/gone)", "<i></i>"),
		("![a][r]\n\n[r]: /old", "<b></b>"),
		("[a]({x})", "<u t=\"{x}\">a</u>"),
		("[a](/{x})", "<u t=\"/{x}\">a</u>"),
		("<http://g>", "<u t=\"http://g\">http://g</u>"),
	]
	cases.all(|(text, want)| Rules.made(opts, "${text}\n") == "<p>${want}</p>")
}

# `highlight`: tokens as spans, neighbours of one kind joined, the rest as text.
expect {
	highlight = |c|
		if c.lang == "roc" {
			Ok([{ kind: "kw", text: "if" }, { kind: "", text: " {" }, { kind: "s", text: "a\n" }, { kind: "s", text: "b" }])
		} else {
			Err("No tokens for `${c.lang}`.")
		}
	Rules.made({ holes: Bool.True, highlight }, "```roc\nif {a\nb\n```\n") == "<pre><code class=\"language-roc\"><span class=\"tok-kw\">if</span> &#123;<span class=\"tok-s\">a\nb</span>\n</code></pre>"
		and Rules.made({ holes: Bool.True, highlight }, "```roc\nif\n```\n") == "1:1 HIGHLIGHT: The tokens do not give the text of this block. Make them again."
		and Rules.made({ holes: Bool.True, highlight }, "a\n\n    b\n") == "3:5 HIGHLIGHT: No tokens for ``."
}
