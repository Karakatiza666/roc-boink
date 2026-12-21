app [main!] { md: "../../packages/markdown/main.roc" }

## Bounded pathological inputs (the list of the CommonMark spec's test suite): `patho CASE N`
## parses the case with N units and checks the shape of the tree. tests/markdown/patho.sh runs
## each case at 1,000 and 2,000 units with a limit of 10 s.
import md.Md

## The text of a case with `n` units.
text : Str, U64 -> Str
text = |case, n|
	match case {
		"brackets" => Str.repeat("[", n).concat("a").concat(Str.repeat("]", n))
		"open_brackets" => Str.repeat("[a ", n)
		"images" => Str.repeat("![", n).concat("a").concat(Str.repeat("](/u)", n))
		"stars" => Str.repeat("*a ", n)
		"star_pairs" => Str.repeat("*a**", n)
		"underscores" => Str.repeat("_a ", n)
		"quotes" => Str.repeat("> ", n).concat("a")
		"lists" => Str.repeat("- ", n).concat("a")
		"backticks" => Str.repeat("`a ", n)
		"tags" => Str.repeat("<a ", n)
		"refs" => Str.repeat("[a]: /u\n", n).concat("[a]")
		"urls" => Str.repeat("www.a.b ", n)
		"auto_underscores" => Str.repeat("www.a_", n)
		"auto_dots" => "www.".concat(Str.repeat("a.", n))
		"ats" => Str.repeat("a@", n)
		"close_parens" => "www.a.b/".concat(Str.repeat(")", n))
		"rows" => "| a |\n|---|\n".concat(Str.repeat("| b |\n", n))
		_ => ""
	}

## The number of inline nodes of a tree (it counts the whole tree: a quadratic walk shows).
count : List(Md.Block) -> U64
count = |bs|
	bs.fold(
		0,
		|acc, b|
			acc
				+ match b {
					Para(items) => inlines(items)
					Heading(h) => inlines(h.content)
					Quote(kids) => count(kids) + 1
					List(l) => l.items.fold(1, |a, it| a + count(it))
					Table(t) => t.rows.len() + inlines(t.head.join())
					_ => 1
				},
	)

inlines : List(Md.Inline) -> U64
inlines = |items|
	items.fold(
		0,
		|acc, i|
			acc
				+ 1
				+ match i {
					Emph(k) | Strong(k) => inlines(k)
					Link(l) => inlines(l.content)
					_ => 0
				},
	)

main! = |args| {
	case = args.get(0) ?? ""
	n = U64.from_str(args.get(1) ?? "0") ?? 0
	src = text(case, n)
	if src.is_empty() {
		echo!("patho: unknown case or size\n")
		Err(Exit(2))
	} else {
		bs = Md.parse(src, { ..Md.default, max_depth: 1000 })
		echo!("${case} ${n.to_str()} ${count(bs).to_str()}\n")
		Ok({})
	}
}
