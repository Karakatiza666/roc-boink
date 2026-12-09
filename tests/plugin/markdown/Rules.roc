## The boink rules of the markdown plugin, with holes on (the default) and a soft line break
## as a space: the `<article>` root, the `<script>` blocks before it, block lines, and the
## map of the copied text.
import md.Markdown

Rules :: [].{

	## The `.boink` text of a markdown text, as the plugin gives it.
	boink : Str -> Str
	boink = |text| Markdown.convert(text, { holes: Bool.True, soft: " " }).text
}

# The blocks go in one root, `<article>`; a block line is copied and ends a paragraph.
expect Rules.boink("{#if x}\nA b\n{:else}\nc\n{/if}\n") == "<article>\n{#if x}\n<p>A b</p>\n{:else}\n<p>c</p>\n{/if}\n</article>\n"

# Indented four columns, a block line is code; with holes off it is text.
expect Rules.boink("    {#if x}\n") == "<article>\n<pre><code>&#123;#if x&#125;\n</code></pre>\n</article>\n"
expect Markdown.convert("{#if x}\n", { holes: Bool.False, soft: " " }).text == "<article>\n<p>&#123;#if x&#125;</p>\n</article>\n"

# A `<script>` block of the top level goes before the root: boink reads scripts there.
expect Rules.boink("# T\n\n<script lang=\"roc\">\nM : {}\n</script>\n") == "<script lang=\"roc\">\nM : {}\n</script>\n<article>\n<h1>T</h1>\n</article>\n"

# A component tag with holes is an HTML block (type 7) and is copied as it is.
expect Rules.boink("<Counter bind:count={count} />\n") == "<article>\n<Counter bind:count={count} />\n</article>\n"

# Copied text is in runs: `Hi` of line 1, column 3, at line 2, column 5 of the output.
expect Markdown.convert("# Hi\n", { holes: Bool.True, soft: " " }).runs == [{ out_line: 2, out_col: 5, src_line: 1, src_col: 3, len: 2 }]

# Inline HTML, also with holes in its tags, is copied; text around it is escaped.
expect Rules.boink("Hi <b class={c}>x & y</b>\n") == "<article>\n<p>Hi <b class={c}>x &amp; y</b></p>\n</article>\n"

# A component tag in a paragraph is inline HTML.
expect Rules.boink("Count: <Counter start={1} /> now\n") == "<article>\n<p>Count: <Counter start={1} /> now</p>\n</article>\n"

# Emphasis, links and code spans; the text of a code span is escaped for boink.
expect Rules.boink("*a* **b** [c](/d \"e\") `{x}`\n") == "<article>\n<p><em>a</em> <strong>b</strong> <a href=\"/d\" title=\"e\">c</a> <code>&#123;x&#125;</code></p>\n</article>\n"

# A reference link; its definition gives no text.
expect Rules.boink("[Boink][b]\n\n[b]: https://example.com\n") == "<article>\n<p><a href=\"https://example.com\">Boink</a></p>\n</article>\n"
