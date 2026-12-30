## A fenced code block with the language `mermaid` as a diagram: inline SVG, drawn when the
## app builds (the package mermaid-diagram). A diagram that does not draw is the error MERMAID
## at its line.
import diagram.Diagram
import Out

Mermaid :: [].{

	## The markup of one diagram, or its errors at a line and column of `source` (1-based, in
	## bytes).
	draw : Str -> Try(Str, List({ line : U64, col : U64, title : Str, text : Str }))
	draw = |source|
		match Diagram.draw(source) {
			Ok(svg) => Ok(markup(svg))
			Err(messages) =>
				Err(
					messages.map(
						|m| {
							# A line that is not known is told as the block's, not as the error's.
							(at, note) =
								match Diagram.locate(source, m) {
									Ok(found) => (found, "")
									Err(_) => ({ line: 1, col: 1 }, " The line of the error is not known: this is the first line of the block.")
								}
							{ line: at.line, col: at.col, title: "MERMAID", text: "${m}${note} To show the block as code, give it another language, such as `text`." }
						},
					),
				)
		}
}

markup : Diagram.Svg -> Str
markup = |svg| {
	children = svg.children.map(
		|e| if (e.text == "") "<${e.tag}${attrs(e.attrs)} />\n" else "<${e.tag}${attrs(e.attrs)}>${Out.escaped(e.text)}</${e.tag}>\n",
	)
	"<figure class=\"mermaid\" style=\"margin: 1em 0\">\n<svg${attrs(svg.attrs)}>\n${Str.join_with(children, "")}</svg>\n</figure>"
}

attrs : List(Diagram.Attr) -> Str
attrs = |list| Str.join_with(list.map(|a| " ${a.name}=\"${Out.escaped(a.value)}\""), "")

expect
	match Mermaid.draw("flowchart LR\n A[\"{a} < & b\"]\n") {
		Ok(m) => m.contains("&#123;a&#125; &lt; &amp; b</text>") and m.contains("aria-label=\"Flowchart\"")
		Err(_) => Bool.False
	}

## A color of the theme is a `var()` in the markup; one of the source is not.
expect
	match Mermaid.draw("flowchart LR\n A --> B\n style B fill:#ffffff\n") {
		Ok(m) => m.split_on("fill:var(--mermaid-node,#ffffff)").len() == 2
		Err(_) => Bool.False
	}

## A line is told only when it is known.
expect
	match Mermaid.draw("flowchart TD\n C[unfinished\n D[unfinished\n") {
		Err([e, ..]) => e.line == 1 and e.text.contains("first line of the block")
		_ => Bool.False
	}

expect
	match Mermaid.draw("flowchart TD\n subgraph s\n  A --> B\n end\n C[unfinished\n") {
		Err([e, ..]) => e.line == 5 and !e.text.contains("first line of the block")
		_ => Bool.False
	}

## The series of a chart have colors that a page can set.
expect
	match Mermaid.draw("pie\n \"Cats\" : 3\n \"Dogs\" : 1\n") {
		Ok(m) => m.contains("fill:var(--mermaid-series-1,#1b8eec)") and m.contains("fill:var(--mermaid-series-2,#e55616)")
		Err(_) => Bool.False
	}

## A fault in a chart is at its line.
expect
	match Mermaid.draw("pie\n \"Cats\" : 3\n \"Dogs\" : many\n") {
		Err([e, ..]) => e.line == 3 and e.text.contains("is not a number") and !e.text.contains("first line of the block")
		_ => Bool.False
	}
