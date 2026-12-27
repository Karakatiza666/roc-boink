import "../../hostlib/test/static.txt" as table : Str
import core.View
import core.Attr
import UrlTests

## Static content as a page has it, against the table that boink's own printer is held to
## (hostlib/test/static.txt, zig/boink/src/statichtml.zig): boink prints the static text of an
## exported site and keeps it out of the export program.
StaticHtmlTests :: [].{}

rows : List({ tree : Str, page : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on("\t") {
				[tree, page] => Ok({ tree, page: UrlTests.decoded(page) })
				_ => Err(NoRow)
			},
	)

expect rows.len() >= 30

Open : { tag : Str, attrs : List(Attr({})), kids : List(View({})) }

# The views of a row's words. The elements that are open are in a list, the last one innermost; the first
# one is no element, it has the roots.
tree_of : Str -> List(View({}))
tree_of = |text| {
	start : List(Open)
	start = [{ tag: "", attrs: [], kids: [] }]
	done = text.split_on(" ").fold(
		start,
		|open, word| {
			top = open.last() ?? { tag: "", attrs: [], kids: [] }
			rest = open.drop_last(1)
			if word == "/" {
				above = rest.last() ?? { tag: "", attrs: [], kids: [] }
				rest.drop_last(1).append({ ..above, kids: above.kids.append(View.el(top.tag, top.attrs, top.kids)) })
			} else if word.starts_with("<") {
				open.append({ tag: UrlTests.decoded(word.drop_prefix("<")), attrs: [], kids: [] })
			} else if word.starts_with("'") {
				rest.append({ ..top, kids: top.kids.append(View.text(UrlTests.decoded(word.drop_prefix("'")))) })
			} else {
				match word.split_first("=") {
					Ok({ before, after }) => rest.append({ ..top, attrs: top.attrs.append(Static(UrlTests.decoded(before), UrlTests.decoded(after))) })
					Err(NotFound) => open
				}
			}
		},
	)
	(done.first() ?? { tag: "", attrs: [], kids: [] }).kids
}

# The rows that the page render has wrong.
expect rows.keep_if(|r| Str.join_with(tree_of(r.tree).map(|v| View.render_page(v, {})), "") != r.page) == []

# A placeholder: a void element in HTML, with an end tag elsewhere, so boink sees the namespace of its place.
expect {
	part = View.el("wbr", [Static("boink-part", "A.0")], [])
	view = View.el("div", [], [part, View.el("svg", [], [part, View.el("desc", [], [part])]), View.show(|_| Bool.True, part)])
	View.render_page(view, {})
		== "<div><wbr boink-part=\"A.0\"><svg><wbr boink-part=\"A.0\"></wbr><desc><wbr boink-part=\"A.0\"></desc></svg><!--boink:show--><wbr boink-part=\"A.0\"><!--/boink:show--></div>"
}
