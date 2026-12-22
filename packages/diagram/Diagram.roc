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
		match Mermaid.draw(meta.source) {
			Ok(picture) => Ok(tree(picture, if (meta.name == "") kind(meta.source) else meta.name, meta.descr))
			Err(problems) => Err(problems.map(message))
		}
	}

	## The line and the column (1-based, in bytes) of `text`, a message of `draw(source)`:
	## the first line with which the source so far gives that message. It draws the source
	## once for each line, so it is for build tools, not for text from strangers.
	locate : Str, Str -> Try({ line : U64, col : U64 }, [Unknown])
	locate = |source, text| {
		lines = access(source).source.split_on("\n")
		var $so_far = ""
		var $n = 0
		for line in lines {
			$n = $n + 1
			$so_far = "${$so_far}${line}\n"
			if $n > 500 {
				break
			}
			match draw($so_far) {
				Err(found) if found.contains(text) => {
					indent = line.to_utf8().find_first_index(|b| b != ' ' and b != '\t') ?? 0
					return Ok({ line: $n, col: indent + 1 })
				}
				_ => {}
			}
		}
		Err(Unknown)
	}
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
## numbers stay), which the `mermaid` package does not take, and their texts.
access : Str -> { source : Str, name : Str, descr : Str }
access = |source| {
	var $out = []
	var $name = ""
	var $descr = []
	var $open = Bool.False
	for line in source.split_on("\n") {
		t = line.trim()
		if $open {
			match t.split_first("}") {
				Ok({ before, .. }) => {
					$descr = $descr.append(before.trim())
					$open = Bool.False
				}
				Err(_) => {
					$descr = $descr.append(t)
				}
			}
			$out = $out.append("")
		} else if t.starts_with("accTitle:") {
			$name = clean(t.drop_prefix("accTitle:").trim())
			$out = $out.append("")
		} else if t.starts_with("accDescr:") {
			$descr = $descr.append(t.drop_prefix("accDescr:").trim())
			$out = $out.append("")
		} else if t.starts_with("accDescr") and t.drop_prefix("accDescr").trim().starts_with("{") {
			rest = t.drop_prefix("accDescr").trim().drop_prefix("{")
			match rest.split_first("}") {
				Ok({ before, .. }) => {
					$descr = $descr.append(before.trim())
				}
				Err(_) => {
					$descr = $descr.append(rest.trim())
					$open = Bool.True
				}
			}
			$out = $out.append("")
		} else {
			$out = $out.append(line)
		}
	}
	{ source: Str.join_with($out, "\n"), name: $name, descr: clean(Str.join_with($descr.keep_if(|s| s != ""), " ")) }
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
