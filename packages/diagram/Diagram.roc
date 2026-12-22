## A Mermaid diagram as an SVG element tree: flowchart, sequence, entity relationship, class
## and state diagrams. The tree holds only `svg`, `desc`, `path` and `text` elements, and no
## `id`, `style` element, link or handler. The only strings from the source are label texts,
## the name and the description, so a writer escapes text and attribute values as usual.
import mermaid.Drawing
import mermaid.Mermaid

Diagram :: [].{

	Attr : { name : Str, value : Str }

	## A child of the `svg` element: `path`, `text` or `desc`. `text` is its text content.
	Element : { tag : Str, attrs : List(Attr), text : Str }

	## The `svg` element: its attributes and its children, in paint order.
	Svg : { attrs : List(Attr), children : List(Element) }

	## The diagram of `source`, or what is wrong with it (one message or more).
	##
	## `accTitle:` sets the name of the diagram (`aria-label`; else its kind) and `accDescr:`
	## or `accDescr { ... }` its description (a `desc` element).
	draw : Str -> Try(Svg, List(Str))
	draw = |source| {
		meta = access(source)
		if meta.bad_line != 0 {
			Err([meta.bad])
		} else if header(meta.source) == Err(None) {
			Err([no_diagram])
		} else {
			match Mermaid.draw(meta.source) {
				Ok(picture) => Ok(tree(picture, if (meta.name == "") kind(meta.source) else meta.name, meta.descr))
				Err(problems) => Err(problems.map(|p| explain(message(p), meta.source)))
			}
		}
	}

	## The line and the column (1-based, in bytes) of `text`, a message of `draw(source)`, or
	## `Err(Unknown)` when no line is known to be its cause. For a fault of the syntax it is a
	## line without which the diagram draws. It draws the source once for each line that it
	## tries, so it is for build tools, not for text from strangers.
	locate : Str, Str -> Try({ line : U64, col : U64 }, [Unknown])
	locate = |source, text| {
		meta = access(source)
		written = source.split_on("\n")
		if meta.bad_line != 0 {
			if (text == meta.bad) Ok(at(written, meta.bad_line)) else Err(Unknown)
		} else if text == no_diagram {
			Ok({ line: 1, col: 1 })
		} else if text == directive or text == no_kind or text.starts_with("Not supported: diagram type:") {
			match header(meta.source) {
				Ok(n) => Ok(at(written, n))
				Err(_) => Err(Unknown)
			}
		} else {
			lines = meta.source.split_on("\n")
			messages =
				match draw(source) {
					Err(found) => found
					Ok(_) => []
				}
			# The lines that hold the text the message names are tried first.
			near = (text.split_on("`").get(1) ?? "").trim()
			numbers = lines.fold_with_index([], |acc, line, i| if (line.trim() == "") acc else acc.append(i + 1))
			named = |n| near != "" and (lines.get(n - 1) ?? "").contains(near)
			order = numbers.keep_if(named).concat(numbers.drop_if(named))
			if lines.len() > 300 {
				return Err(Unknown)
			}
			for n in order {
				rest = Str.join_with(lines.map_with_index(|line, i| if (i + 1 == n) "" else line), "\n")
				fixed =
					match draw(rest) {
						Ok(_) => Bool.True
						Err(found) => !found.contains(text) and found.all(|m| messages.contains(m))
					}
				if fixed {
					return Ok(at(written, n))
				}
			}
			Err(Unknown)
		}
	}
}

no_diagram : Str
no_diagram = "The block has no diagram."

directive : Str
directive = "A `%%{...}%%` directive is not supported: remove it."

no_kind : Str
no_kind = "The block does not start with a kind of diagram, such as `flowchart`."

## A clearer message for a first line in which the `mermaid` package finds no kind.
explain : Str, Str -> Str
explain = |text, source|
	if text != "Not supported: diagram type: ." {
		text
	} else {
		lines = source.split_on("\n")
		first = match header(source) {
			Ok(n) => (lines.get(n - 1) ?? "").trim()
			Err(_) => ""
		}
		if (first.starts_with("%%{")) directive else no_kind
	}

## The number of the first line that is no blank line and no comment.
header : Str -> Try(U64, [None])
header = |source|
	source.split_on("\n").fold_with_index(
		Err(None),
		|acc, line, i| {
			t = line.trim()
			match acc {
				Ok(_) => acc
				Err(_) => if (t == "" or (t.starts_with("%%") and !t.starts_with("%%{"))) acc else Ok(i + 1)
			}
		},
	)

## The line `n` with the column of its first byte that is no white space.
at : List(Str), U64 -> { line : U64, col : U64 }
at = |lines, n| {
	indent = (lines.get(n - 1) ?? "").to_utf8().find_first_index(|b| b != ' ' and b != '\t') ?? 0
	{ line: n, col: indent + 1 }
}

message : Mermaid.Problem -> Str
message = |problem|
	match problem {
		Syntax({ near }) => if (near.trim() == "") "This line is not complete or not valid in this diagram." else "The text near `${near.trim()}` is not valid in this diagram."
		Unsupported(what) => "Not supported: ${what}."
		NotAFlowchart => "This is not a flowchart."
		TooManyEdges => "The diagram has too many edges."
		MissingLinkStyleEdge(edge) => "`linkStyle` names an edge that the diagram does not have: ${edge}."
		UnnamedGroup => "A subgraph has no name."
		InvalidTheme(field) => "The theme value `${field}` is not valid."
	}

## The source without its `accTitle` and `accDescr` lines (each is an empty line, so line
## numbers stay), which the `mermaid` package does not take, their texts, and a fault of
## `accDescr {` with its line (0: none).
access : Str -> { source : Str, name : Str, descr : Str, bad : Str, bad_line : U64 }
access = |source| {
	var $out = []
	var $name = ""
	var $descr = []
	var $open = 0
	var $bad = ""
	var $bad_line = 0
	var $n = 0
	for line in source.split_on("\n") {
		$n = $n + 1
		t = line.trim()
		# The part of the line inside the braces of `accDescr`, when the line has one.
		inside =
			if $open != 0 {
				Ok(t)
			} else if t.starts_with("accDescr") and t.drop_prefix("accDescr").trim().starts_with("{") {
				Ok(t.drop_prefix("accDescr").trim().drop_prefix("{"))
			} else {
				Err(None)
			}
		match inside {
			Ok(part) => {
				match part.split_first("}") {
					Ok({ before, after }) => {
						$descr = $descr.append(before.trim())
						$open = 0
						if after.trim() != "" and $bad_line == 0 {
							$bad = "Text after the `}` of `accDescr`: put it on the next line."
							$bad_line = $n
						}
					}
					Err(_) => {
						$descr = $descr.append(part.trim())
						if $open == 0 {
							$open = $n
						}
					}
				}
				$out = $out.append("")
			}
			Err(_) =>
				if t.starts_with("accTitle:") {
					$name = clean(t.drop_prefix("accTitle:").trim())
					$out = $out.append("")
				} else if t.starts_with("accDescr:") {
					$descr = $descr.append(t.drop_prefix("accDescr:").trim())
					$out = $out.append("")
				} else {
					$out = $out.append(line)
				}
		}
	}
	if $open != 0 {
		$bad = "`accDescr {` has no `}`."
		$bad_line = $open
	}
	{ source: Str.join_with($out, "\n"), name: $name, descr: clean(Str.join_with($descr.keep_if(|s| s != ""), " ")), bad: $bad, bad_line: $bad_line }
}

## The name of a diagram with no `accTitle`, from its first line.
kind : Str -> Str
kind = |source| {
	first = source.split_on("\n").map(|l| l.trim()).keep_if(|l| l != "" and !l.starts_with("%%")).first() ?? ""
	if first.starts_with("sequenceDiagram") {
		"Sequence diagram"
	} else if first.starts_with("erDiagram") {
		"Entity relationship diagram"
	} else if first.starts_with("classDiagram") {
		"Class diagram"
	} else if first.starts_with("stateDiagram") {
		"State diagram"
	} else {
		"Flowchart"
	}
}

## Text without the control characters, which neither HTML nor Roc source holds.
clean : Str -> Str
clean = |s| Str.from_utf8_lossy(s.to_utf8().keep_if(|b| b >= 0x20 and b != 0x7F))

attr : Str, Str -> Diagram.Attr
attr = |name, value| { name, value }

tree : Drawing.Picture, Str, Str -> Diagram.Svg
tree = |picture, name, descr| {
	view = picture.view
	width = number(view.width.max(0))
	height = number(view.height.max(0))
	desc : List(Diagram.Element)
	desc = if (descr == "") [] else [{ tag: "desc", attrs: [], text: descr }]
	{
		attrs: [
			attr("viewBox", "${number(view.x)} ${number(view.y)} ${width} ${height}"),
			attr("width", width),
			attr("height", height),
			attr("role", "img"),
			attr("aria-label", name),
			# A wide diagram shrinks to the width of its place.
			attr("style", "max-width: 100%; height: auto"),
		],
		children: picture.items.fold(desc, add),
	}
}

add : List(Diagram.Element), Drawing.Item -> List(Diagram.Element)
add = |out, item|
	match item {
		Shape(shape) => {
			fill = match shape.paint.fill {
				NoFill => "none"
				Fill(c) => color(c)
			}
			stroke = match shape.paint.stroke {
				NoStroke => []
				Stroke(s) => [attr("stroke", color(s.color)), attr("stroke-width", number(s.width))]
			}
			d = path_data(shape.path)
			if d == "" or (fill == "none" and stroke.is_empty()) {
				out
			} else {
				out.append({ tag: "path", attrs: [attr("d", d), attr("fill", fill)].concat(stroke), text: "" })
			}
		}
		Text(label) => out.append(text_element(label, []))
		StyledText(styled) => {
			italic = if (styled.italic) [attr("font-style", "italic")] else []
			underline = if (styled.underline) [attr("text-decoration", "underline")] else []
			bold = if (styled.bold) [attr("font-weight", "bold")] else []
			out.append(text_element(styled.label, italic.concat(underline).concat(bold)))
		}
	}

text_element : Drawing.Label, List(Diagram.Attr) -> Diagram.Element
text_element = |label, more| {
	anchor = match label.align {
		Start => []
		Center => [attr("text-anchor", "middle")]
		End => [attr("text-anchor", "end")]
	}
	{
		tag: "text",
		attrs: [
			attr("x", number(label.origin.x)),
			attr("y", number(label.origin.y)),
			# The typeface the labels are measured with; it is not embedded.
			attr("font-family", "Inter, sans-serif"),
			attr("font-size", number(label.size)),
			attr("fill", color(label.color)),
		].concat(anchor).concat(more),
		text: clean(label.text),
	}
}

path_data : List(Drawing.Segment) -> Str
path_data = |path| {
	pt = |p| "${number(p.x)} ${number(p.y)}"
	Str.join_with(
		path.map(
			|segment|
				match segment {
					MoveTo(p) => "M${pt(p)}"
					LineTo(p) => "L${pt(p)}"
					CubicTo(c) => "C${pt(c.control_1)} ${pt(c.control_2)} ${pt(c.end)}"
					Close => "Z"
				},
		),
		"",
	)
}

## `#rrggbb`.
color : Drawing.Color -> Str
color = |c| {
	digit = |d| if (d < 10) '0' + d else 'a' + d - 10
	Str.from_utf8_lossy([c.red, c.green, c.blue].fold(['#'], |acc, b| acc.append(digit(b // 16)).append(digit(b % 16))))
}

## A number with at most three decimals, no exponent and no `-0`; `0` for one that is not
## finite or too large.
number : F64 -> Str
number = |value| {
	scaled = if (F64.is_finite(value) and value.abs() < 9.0e12) (value * 1000).round_to_i64_try() ?? 0 else 0
	magnitude = scaled.abs()
	sign = if (scaled < 0) "-" else ""
	whole = (magnitude // 1000).to_str()
	digits = (1000 + magnitude % 1000).to_str().to_utf8().drop_first(1)
	var $len = digits.len()
	while $len > 0 and (digits.get($len - 1) ?? '0') == '0' {
		$len = $len - 1
	}
	if ($len == 0) "${sign}${whole}" else "${sign}${whole}.${Str.from_utf8_lossy(digits.take_first($len))}"
}

expect number(-0.0001) == "0"
expect number(-3.5) == "-3.5"
expect number(1.0005) == "1.001"
expect number(12) == "12"
expect color({ red: 40, green: 37, blue: 61 }) == "#28253d"

## One of each supported kind draws, with its name; no `id` in any of them, so two on a
## page do not clash.
expect [
	("flowchart LR\n A --> B\n", "Flowchart"),
	("sequenceDiagram\n A->>B: Hi\n", "Sequence diagram"),
	("erDiagram\n A ||--o{ B : has\n", "Entity relationship diagram"),
	("classDiagram\n A <|-- B\n", "Class diagram"),
	("stateDiagram-v2\n [*] --> Idle\n", "State diagram"),
].all(
	|(source, name)|
		match Diagram.draw(source) {
			Ok(svg) =>
				svg.attrs.contains(attr("aria-label", name))
					and svg.children.any(|e| e.tag == "text")
					and svg.children.all(|e| (e.tag == "path" or e.tag == "text") and !e.attrs.any(|a| a.name == "id"))
			Err(_) => Bool.False
		},
)

expect
	match Diagram.draw("flowchart TD\n accTitle: Sign in\n accDescr {\n  The user\n  signs in.\n }\n A --> B\n") {
		Ok(svg) => svg.attrs.contains(attr("aria-label", "Sign in")) and svg.children.first() == Ok({ tag: "desc", attrs: [], text: "The user signs in." })
		Err(_) => Bool.False
	}

expect Diagram.draw("pie\n") == Err(["Not supported: diagram type: pie."])
expect Diagram.locate("\npie\n  title x\n", "Not supported: diagram type: pie.") == Ok({ line: 2, col: 1 })

## The elements are those of the package's own SVG writer (`Mermaid.svg`), attribute by
## attribute.
expect {
	source = "flowchart LR\n A[\"a & {c} < d\"] -->|yes| B{Choice}\n subgraph s [Group]\n  C((x)) -.-> D[(db)]\n end\n"
	written =
		match Diagram.draw(source) {
			Ok(svg) =>
				svg.children.map(
					|e| {
						attrs = e.attrs.fold("", |acc, a| "${acc} ${a.name}=\"${xml(a.value)}\"")
						if (e.tag == "text") "<text${attrs}>${xml(e.text)}</text>" else "<${e.tag}${attrs}/>"
					},
				)
			Err(_) => []
		}
	match Mermaid.svg(source) {
		Ok(text) => !written.is_empty() and written == text.trim().split_on("\n").drop_first(1).drop_last(1)
		Err(_) => Bool.False
	}
}

xml : Str -> Str
xml = |s|
	Str.join_with(Str.join_with(Str.join_with(Str.join_with(s.split_on("&"), "&amp;").split_on("<"), "&lt;").split_on(">"), "&gt;").split_on("\""), "&quot;")

expect Diagram.draw("flowchart TD\n accDescr {\n A --> B\n") == Err(["`accDescr {` has no `}`."])
expect Diagram.locate("flowchart TD\n accDescr {\n A --> B\n", "`accDescr {` has no `}`.") == Ok({ line: 2, col: 2 })
expect Diagram.draw("flowchart TD\n accDescr { a } A --> B\n") == Err(["Text after the `}` of `accDescr`: put it on the next line."])
expect Diagram.draw("flowchart TD\n accDescr {\n a\n } A --> B\n") == Err(["Text after the `}` of `accDescr`: put it on the next line."])

## An open block before the bad line does not take its place.
expect {
	source = "flowchart TD\n subgraph s\n  A --> B\n end\n C[unfinished\n"
	match Diagram.draw(source) {
		Err([m, ..]) => Diagram.locate(source, m) == Ok({ line: 5, col: 2 })
		_ => Bool.False
	}
}

## With two bad lines no single line is the cause: the line is not known.
expect {
	source = "flowchart TD\n C[unfinished\n D[unfinished\n"
	match Diagram.draw(source) {
		Err([m, ..]) => Diagram.locate(source, m) == Err(Unknown)
		_ => Bool.False
	}
}

expect Diagram.draw("") == Err(["The block has no diagram."])
expect Diagram.draw("\n%% a comment\n") == Err(["The block has no diagram."])
expect Diagram.draw("%%{init: {}}%%\nsequenceDiagram\n A->>B: Hi\n") == Err(["A `%%{...}%%` directive is not supported: remove it."])
expect Diagram.locate("\n%%{init: {}}%%\nsequenceDiagram\n", "A `%%{...}%%` directive is not supported: remove it.") == Ok({ line: 2, col: 1 })
