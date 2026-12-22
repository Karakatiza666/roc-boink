## The markdown plugin (plugins/markdown) with `mermaid` code blocks as diagrams
## (`packages/diagram`). A diagram that does not draw is the error MERMAID at its line.
import diagram.Diagram
import md.Markdown
import plugin.BoinkPlugin exposing [Plugin]

MarkdownMermaid :: [].{

	plugin : Plugin(Markdown.Options, Markdown.Options)
	plugin = Markdown.plugin_with([{ lang: "mermaid", draw }])

	## The markup of one diagram, or its errors.
	draw : Str -> Try(Str, List({ line : U64, col : U64, title : Str, text : Str }))
	draw = |source|
		match Diagram.draw(source) {
			Ok(svg) => Ok(markup(svg))
			Err(messages) =>
				Err(
					messages.map(
						|m| {
							at = Diagram.locate(source, m) ?? { line: 1, col: 1 }
							{ line: at.line, col: at.col, title: "MERMAID", text: "${m} To show the block as code, give it another language, such as `text`." }
						},
					),
				)
		}
}

markup : Diagram.Svg -> Str
markup = |svg| {
	children = svg.children.map(
		|e| if (e.text == "") "<${e.tag}${attrs(e.attrs)} />\n" else "<${e.tag}${attrs(e.attrs)}>${Markdown.escape(e.text)}</${e.tag}>\n",
	)
	"<figure class=\"mermaid\" style=\"margin: 1em 0\">\n<svg${attrs(svg.attrs)}>\n${Str.join_with(children, "")}</svg>\n</figure>"
}

attrs : List(Diagram.Attr) -> Str
attrs = |list| Str.join_with(list.map(|a| " ${a.name}=\"${Markdown.escape(a.value)}\""), "")

expect
	match MarkdownMermaid.draw("flowchart LR\n A[\"{a} < & b\"]\n") {
		Ok(m) => m.contains("&#123;a&#125; &lt; &amp; b</text>") and m.contains("aria-label=\"Flowchart\"")
		Err(_) => Bool.False
	}
