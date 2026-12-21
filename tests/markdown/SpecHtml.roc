## Test only: the tree of `Md.parse` as the HTML of the CommonMark spec's examples (one block
## per line, `<p>` left out in a tight list; a soft line break is a line end).
## A table is the HTML of the GFM spec (`align="center"` on a cell).
import md.Md

SpecHtml :: [].{

	## The spec HTML of blocks.
	html : List(Md.Block) -> Str
	html = |bs| blocks("", bs, Bool.False)
}

cr : Str -> Str
cr = |out| if (out.is_empty() or out.ends_with("\n")) out else out.concat("\n")

blocks : Str, List(Md.Block), Bool -> Str
blocks = |out, bs, tight| bs.fold(out, |acc, b| block(acc, b, tight))

block : Str, Md.Block, Bool -> Str
block = |out, b, tight|
	match b {
		Para(items) =>
			if tight {
				inlines(out, items)
			} else {
				cr(out).concat("<p>") |> inlines(items) |> Str.concat("</p>") |> cr
			}

		Heading(h) => {
			t = h.level.to_str()
			cr(out).concat("<h${t}>") |> inlines(h.content) |> Str.concat("</h${t}>") |> cr
		}
		Rule => cr(out).concat("<hr />") |> cr
		Code(c) => {
			word = (c.info.split_on(" ").first() ?? "").split_on("\t").first() ?? ""
			open = if (word.is_empty()) "<pre><code>" else "<pre><code class=\"language-${esc(word)}\">"
			body = if (c.text.is_empty()) "" else "${esc(c.text)}\n"
			cr(out).concat(open).concat(body).concat("</code></pre>") |> cr
		}
		Html(h) => cr(out).concat(h).concat("\n")
		Quote(kids) => cr(out).concat("<blockquote>") |> cr |> blocks(kids, Bool.False) |> cr |> Str.concat("</blockquote>") |> cr
		List(l) => {
			open =
				if !l.ordered {
					"<ul>"
				} else if l.start == 1 {
					"<ol>"
				} else {
					"<ol start=\"${l.start.to_str()}\">"
				}
			close = if (l.ordered) "</ol>" else "</ul>"
			w = cr(out).concat(open) |> cr
			l.items.fold(w, |acc, it| cr(acc).concat("<li>") |> blocks(it, l.tight) |> Str.concat("</li>") |> cr).concat(close) |> cr
		}
		Table(t) => {
			w = cr(out).concat("<table>\n<thead>\n") |> row(t.head, t.aligns, "th") |> Str.concat("</thead>\n")
			w2 = if (t.rows.is_empty()) w else t.rows.fold(w.concat("<tbody>\n"), |acc, r| row(acc, r, t.aligns, "td")).concat("</tbody>\n")
			w2.concat("</table>") |> cr
		}
	}

row : Str, List(List(Md.Inline)), List(Md.Align), Str -> Str
row = |out, cells, aligns, tag| {
	w = out.concat("<tr>\n")
	aligns.fold_with_index(
		w,
		|acc, a, i| {
			style =
				match a {
					Plain => ""
					Left => " align=\"left\""
					Center => " align=\"center\""
					Right => " align=\"right\""
				}
			acc.concat("<${tag}${style}>") |> inlines(cells.get(i) ?? []) |> Str.concat("</${tag}>\n")
		},
	).concat("</tr>\n")
}

inlines : Str, List(Md.Inline) -> Str
inlines = |out, items| items.fold(out, |acc, i| inline(acc, i))

inline : Str, Md.Inline -> Str
inline = |out, i|
	match i {
		Text(s) => out.concat(esc(s))
		Code(s) => out.concat("<code>${esc(s)}</code>")
		Soft => out.concat("\n")
		Hard => out.concat("<br />\n")
		Emph(kids) => out.concat("<em>") |> inlines(kids) |> Str.concat("</em>")
		Strong(kids) => out.concat("<strong>") |> inlines(kids) |> Str.concat("</strong>")
		Link(l) => out.concat("<a href=\"${esc(url(l.dest))}\"${title_attr(l.title)}>") |> inlines(l.content) |> Str.concat("</a>")
		Image(m) => out.concat("<img src=\"${esc(url(m.src))}\" alt=\"${esc(m.alt)}\"${title_attr(m.title)} />")
		Html(h) => out.concat(h)
	}

title_attr : Str -> Str
title_attr = |t| if (t.is_empty()) "" else " title=\"${esc(t)}\""

## `& < > "` as entities.
esc : Str -> Str
esc = |s| s.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;").replace_each("\"", "&quot;")

## A destination with the bytes that a URL cannot hold as `%XX`; a `%` that starts a valid `%XX` stays.
url : Str -> Str
url = |d| {
	bytes = d.to_utf8()
	hex = |b| (b >= '0' and b <= '9') or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')
	digits = "0123456789ABCDEF".to_utf8()
	out =
		bytes.fold_with_index(
			[],
			|acc, b, i| {
				keep =
					(b >= 'a' and b <= 'z')
						or (b >= 'A' and b <= 'Z')
						or (b >= '0' and b <= '9')
						or ";/?:@&=+$,-_.!~*'()#".to_utf8().contains(b)
						or (b == '%' and hex(bytes.get(i + 1) ?? 0) and hex(bytes.get(i + 2) ?? 0))
				if keep {
					acc.append(b)
				} else {
					acc.concat(['%', digits.get((b // 16).to_u64()) ?? '0', digits.get((b % 16).to_u64()) ?? '0'])
				}
			},
		)
	Str.from_utf8_lossy(out)
}
