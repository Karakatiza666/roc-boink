## The examples of the CommonMark spec, version 0.31.2 (CC BY-SA 4.0), through `Md.parse`
## and `SpecHtml`: the same 650 examples as the plugin test (tests/plugin/markdown/Spec.roc;
## `spec.sh` makes the data, and `zig build test-roc` runs it first). Tables and autolinks
## are off, as the spec has neither.
import md.Md
import SpecHtml
import "../plugin/markdown/commonmark.txt" as data : Str

SpecMd :: [].{

	Example : { n : U64, md : Str, html : Str }

	## The examples of a text in the form of `commonmark.txt`.
	examples : Str -> List(Example)
	examples = |text|
		text.split_on("%%% example ").drop_first(1).keep_oks(
			|part| {
				head = part.split_first("\n")?
				body = head.after.split_first("%%% html\n")?
				want = body.after.split_first("%%% end\n")?
				n = U64.from_str(head.before) ? |_| NoNumber
				Ok({ n, md: body.before, html: want.before })
			},
		)

	## The HTML of `Md.parse` for a markdown text.
	html : Str -> Str
	html = |text| SpecHtml.html(Md.parse(text, { tables: Bool.False, autolinks: Bool.False, ids: Bool.False, max_depth: 1000 }))

	## The numbers of the examples whose output differs.
	failed : List(Example) -> List(U64)
	failed = |exs| exs.keep_if(|ex| html(ex.md) != ex.html).map(|ex| ex.n)
}

# Every example of commonmark.txt gives the spec's HTML. `dbg` names those that do not.
expect {
	exs = SpecMd.examples(data)
	bad = SpecMd.failed(exs)
	dbg bad
	exs.len() == 650 and bad == []
}
