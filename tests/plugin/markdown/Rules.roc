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
