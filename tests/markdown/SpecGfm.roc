## The examples of the GFM spec 0.29-gfm (CC BY-SA 4.0), sections "Tables (extension)" and
## "Autolinks (extension)", through `Md.parse` with the default options and `SpecHtml`.
## `gfm.sh` makes the data (tests/markdown/gfm.txt); `zig build test-roc` runs it first.
import md.Md
import SpecHtml
import SpecMd
import "gfm.txt" as data : Str

SpecGfm :: [].{

	## The HTML of `Md.parse` (tables and autolinks on) for a markdown text.
	html : Str -> Str
	html = |text| SpecHtml.html(Md.parse(text, { ..Md.default, ids: Bool.False }))

	## The numbers of the examples whose output differs.
	failed : List(SpecMd.Example) -> List(U64)
	failed = |exs| exs.keep_if(|ex| html(ex.md) != ex.html).map(|ex| ex.n)
}

# The 8 table examples and the 11 autolink examples all give the spec's HTML. `dbg` names those that do not.
expect {
	exs = SpecMd.examples(data)
	bad = SpecGfm.failed(exs)
	dbg bad
	exs.len() == 19 and bad == []
}
