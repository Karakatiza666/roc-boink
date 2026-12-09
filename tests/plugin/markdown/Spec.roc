## Examples of the CommonMark spec, version 0.31.2 (https://spec.commonmark.org/0.31.2/,
## CC BY-SA 4.0), as data. They are not in git: `spec.sh` downloads the pinned `spec.json`
## once (it checks the sha256) and `spec.py` writes `commonmark.txt`, each example that the
## plugin covers (`spec.py` lists the covered and skipped examples), with its number, its
## markdown and the HTML of the spec. `zig build test-roc` runs `spec.sh` first; with no
## spec, `spec.sh` fails and removes `commonmark.txt`, so this module does not compile. The plugin runs with holes off and
## soft line breaks as line ends (the spec's form; the plugin writes a space). Its output
## writes `{` and `}` as `&#123;` and `&#125;`; the test reads them back.
import md.Markdown
import "commonmark.txt" as data : Str

Spec :: [].{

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

	## The HTML of the plugin for a markdown text, in the spec's form.
	html : Str -> Str
	html = |text|
		Markdown.convert(text, { holes: Bool.False, soft: "\n", page: Bool.False }).text
			|> Str.replace_first("<article>\n", "")
			|> Str.drop_suffix("</article>\n")
			|> Str.replace_each("&#123;", "{")
			|> Str.replace_each("&#125;", "}")

	## The numbers of the examples whose output differs.
	failed : List(Example) -> List(U64)
	failed = |exs| exs.keep_if(|ex| html(ex.md) != ex.html).map(|ex| ex.n)
}

# Every example of commonmark.txt gives the spec's HTML. `dbg` names those that do not.
expect {
	exs = Spec.examples(data)
	bad = Spec.failed(exs)
	dbg bad
	exs.len() > 200 and bad == []
}
