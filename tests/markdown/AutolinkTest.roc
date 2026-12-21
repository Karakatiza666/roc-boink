## The rules AL1 to AL7 of GFM extended autolinks (packages/markdown/Autolink.roc), through `Md.parse`.
import md.Md

AutolinkTest :: [].{

	## The inlines of the first paragraph of a text, with the default options (autolinks on).
	items : Str -> List(Md.Inline)
	items = |s| AutolinkTest.items_with(s, Md.default)

	## The inlines of the first paragraph of a text, with the given options.
	items_with : Str, Md.Opts -> List(Md.Inline)
	items_with = |s, opts|
		match Md.parse(s, opts).first() {
			Ok(Para(kids)) => kids
			_ => []
		}

	tx : Str -> Md.Inline
	tx = |s| Md.Inline.Text(s)

	## An extended autolink with the text `t` and the destination `d`.
	ln : Str, Str -> Md.Inline
	ln = |t, d| Md.Inline.Link({ dest: d, title: "", content: [Md.Inline.Text(t)], auto: Extended })

	## `s` is one extended autolink for the whole text, with the destination `d`.
	whole : Str, Str -> Bool
	whole = |s, d| AutolinkTest.items(s) == [AutolinkTest.ln(s, d)]

	## `s` has no autolink: it is one `Text`.
	none : Str -> Bool
	none = |s| AutolinkTest.items(s) == [AutolinkTest.tx(s)]
}

# AL7: the link, its content, and the text before and after.
expect AutolinkTest.items("see www.a.com/x now") == [AutolinkTest.tx("see "), AutolinkTest.ln("www.a.com/x", "http://www.a.com/x"), AutolinkTest.tx(" now")]
expect AutolinkTest.items("https://a.com/x") == [AutolinkTest.ln("https://a.com/x", "https://a.com/x")]
expect AutolinkTest.items("a@b.cc") == [AutolinkTest.ln("a@b.cc", "mailto:a@b.cc")]
expect AutolinkTest.items("x www.a.com y a@b.cc z") == [AutolinkTest.tx("x "), AutolinkTest.ln("www.a.com", "http://www.a.com"), AutolinkTest.tx(" y "), AutolinkTest.ln("a@b.cc", "mailto:a@b.cc"), AutolinkTest.tx(" z")]

# AL1: autolinks off, no link.
expect AutolinkTest.items_with("www.a.com a@b.cc https://a.com", { ..Md.default, autolinks: Bool.False }) == [AutolinkTest.tx("www.a.com a@b.cc https://a.com")]

# AL1: inside code, inline HTML, link content, image alt: no link.
expect AutolinkTest.items("`www.a.com`") == [Md.Inline.Code("www.a.com")]
expect AutolinkTest.items("x <a href=\"http://a.com\">") == [AutolinkTest.tx("x "), Md.Inline.Html("<a href=\"http://a.com\">")]
expect AutolinkTest.items("[www.a.com](/x)") == [Md.Inline.Link({ dest: "/x", title: "", content: [AutolinkTest.tx("www.a.com")], auto: No })]
expect AutolinkTest.items("[see a@b.cc](/x)") == [Md.Inline.Link({ dest: "/x", title: "", content: [AutolinkTest.tx("see a@b.cc")], auto: No })]
expect AutolinkTest.items("![www.a.com](/x)") == [Md.Inline.Image({ src: "/x", title: "", alt: "www.a.com" })]
expect AutolinkTest.items("<http://a.com>") == [Md.Inline.Link({ dest: "http://a.com", title: "", content: [AutolinkTest.tx("http://a.com")], auto: Angle })]
# A code block and an HTML block.
expect Md.parse("    www.a.com\n", Md.default) == [Md.Block.Code({ info: "", text: "www.a.com" })]

# AL1: text in emphasis, a heading and a table cell is linked.
expect AutolinkTest.items("*www.a.com*") == [Md.Inline.Emph([AutolinkTest.ln("www.a.com", "http://www.a.com")])]
expect AutolinkTest.items("**a www.a.com**") == [Md.Inline.Strong([AutolinkTest.tx("a "), AutolinkTest.ln("www.a.com", "http://www.a.com")])]
expect Md.parse("# www.a.com\n", { ..Md.default, ids: Bool.False }) == [Md.Block.Heading({ level: 1, id: "", content: [AutolinkTest.ln("www.a.com", "http://www.a.com")] })]
expect
	Md.parse("| a |\n|---|\n| www.a.com |\n", Md.default)
		== [Md.Block.Table({ aligns: [Plain], head: [[AutolinkTest.tx("a")]], rows: [[[AutolinkTest.ln("www.a.com", "http://www.a.com")]]] })]

# BM6 with AL1: no link deeper than max_depth.
expect AutolinkTest.items_with("*www.a.com*", { ..Md.default, max_depth: 1 }) == [Md.Inline.Emph([AutolinkTest.tx("www.a.com")])]
expect AutolinkTest.items_with("*www.a.com*", { ..Md.default, max_depth: 2 }) == [Md.Inline.Emph([AutolinkTest.ln("www.a.com", "http://www.a.com")])]

# AL2: the start of a link.
expect AutolinkTest.none("xwww.a.com")
expect AutolinkTest.none("xhttp://a.com")
expect AutolinkTest.items("a\twww.a.com") == [AutolinkTest.tx("a\t"), AutolinkTest.ln("www.a.com", "http://www.a.com")]
expect AutolinkTest.items("a\nwww.a.com") == [AutolinkTest.tx("a"), Md.Inline.Soft, AutolinkTest.ln("www.a.com", "http://www.a.com")]
expect AutolinkTest.items("a_www.a.com") == [AutolinkTest.tx("a_"), AutolinkTest.ln("www.a.com", "http://www.a.com")]
expect AutolinkTest.items("a~www.a.com") == [AutolinkTest.tx("a~"), AutolinkTest.ln("www.a.com", "http://www.a.com")]
expect AutolinkTest.items("a*www.a.com") == [AutolinkTest.tx("a*"), AutolinkTest.ln("www.a.com", "http://www.a.com")]
expect AutolinkTest.items("(www.a.com)") == [AutolinkTest.tx("("), AutolinkTest.ln("www.a.com", "http://www.a.com"), AutolinkTest.tx(")")]
expect AutolinkTest.items("a [b] www.a.com") == [AutolinkTest.tx("a [b] "), AutolinkTest.ln("www.a.com", "http://www.a.com")]

# AL3: the scheme (ASCII case ignored for http, https, ftp) and the domain.
expect AutolinkTest.whole("HTTP://A.com/x", "HTTP://A.com/x")
expect AutolinkTest.whole("Https://a.com", "Https://a.com")
expect AutolinkTest.whole("ftp://foo.bar.baz", "ftp://foo.bar.baz")
expect AutolinkTest.none("http://localhost")
expect AutolinkTest.none("http://")
expect AutolinkTest.whole("www.localhost", "http://www.localhost")
expect AutolinkTest.none("www.")
expect AutolinkTest.none("www.a..b")
expect AutolinkTest.none("www..a.com")
expect AutolinkTest.none("WWW.a.com")
expect AutolinkTest.whole("www.a-b.com", "http://www.a-b.com")
expect AutolinkTest.whole("www.bücher.de", "http://www.bücher.de")

# AL3: no `_` in the last two segments of the domain.
expect AutolinkTest.none("www.a_b.com")
expect AutolinkTest.none("www.a.b_c")
expect AutolinkTest.none("www.a.com_x.org")
expect AutolinkTest.none("http://a_b.com")
expect AutolinkTest.whole("www.a_b.c.com", "http://www.a_b.c.com")
expect AutolinkTest.whole("www.a.com/b_c", "http://www.a.com/b_c")

# AL4: the path ends at white space and at `<`.
expect AutolinkTest.items("www.a.com/b?c=d#e rest") == [AutolinkTest.ln("www.a.com/b?c=d#e", "http://www.a.com/b?c=d#e"), AutolinkTest.tx(" rest")]
expect AutolinkTest.items("www.a.com/he<lp") == [AutolinkTest.ln("www.a.com/he", "http://www.a.com/he"), AutolinkTest.tx("<lp")]
expect AutolinkTest.items("www.a.com/x\ty") == [AutolinkTest.ln("www.a.com/x", "http://www.a.com/x"), AutolinkTest.tx("\ty")]

# AL5: trailing punctuation is not part of the link (`?`, `!`, `.`, `,`, `:`, `*`, `_`, `~`), and it repeats.
expect AutolinkTest.items("www.a.com/b?") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("?")]
expect AutolinkTest.items("www.a.com/b!") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("!")]
expect AutolinkTest.items("www.a.com/b.") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx(".")]
expect AutolinkTest.items("www.a.com/b,") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx(",")]
expect AutolinkTest.items("www.a.com/b:") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx(":")]
expect AutolinkTest.items("www.a.com/b*") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("*")]
expect AutolinkTest.items("www.a.com/b_") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("_")]
expect AutolinkTest.items("www.a.com/b~") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("~")]
expect AutolinkTest.items("www.a.com/b?!.,:") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("?!.,:")]
expect AutolinkTest.items("www.a.com.") == [AutolinkTest.ln("www.a.com", "http://www.a.com"), AutolinkTest.tx(".")]
expect AutolinkTest.whole("www.a.com/a.b", "http://www.a.com/a.b")
expect AutolinkTest.whole("www.a.com/?a=b,c", "http://www.a.com/?a=b,c")

# AL5: a trailing `)` is cut while there are more `)` than `(`.
expect AutolinkTest.whole("www.a.com/b(c)", "http://www.a.com/b(c)")
expect AutolinkTest.items("www.a.com/b(c)))") == [AutolinkTest.ln("www.a.com/b(c)", "http://www.a.com/b(c)"), AutolinkTest.tx("))")]
expect AutolinkTest.items("www.a.com/b)") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx(")")]
expect AutolinkTest.items("(www.a.com/b(c))") == [AutolinkTest.tx("("), AutolinkTest.ln("www.a.com/b(c)", "http://www.a.com/b(c)"), AutolinkTest.tx(")")]
expect AutolinkTest.whole("www.a.com/(b))+ok", "http://www.a.com/(b))+ok")
expect AutolinkTest.items("www.a.com/b).") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx(").")]

# AL5: a trailing `&name;` (letters or digits) is cut, then the rules repeat.
expect AutolinkTest.items("www.a.com/b&hl;") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("&hl;")]
expect AutolinkTest.items("www.a.com/b&a1;") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("&a1;")]
expect AutolinkTest.items("www.a.com/b?&hl;") == [AutolinkTest.ln("www.a.com/b", "http://www.a.com/b"), AutolinkTest.tx("?&hl;")]
expect AutolinkTest.whole("www.a.com/b&hl=en", "http://www.a.com/b&hl=en")
expect AutolinkTest.whole("www.a.com/b;", "http://www.a.com/b;")
expect AutolinkTest.whole("www.a.com/b&;", "http://www.a.com/b&;")

# AL6: an email.
expect AutolinkTest.whole("foo@bar.baz", "mailto:foo@bar.baz")
expect AutolinkTest.whole("a.b-c_d+e@a-b.c_d.org", "mailto:a.b-c_d+e@a-b.c_d.org")
expect AutolinkTest.items("a.b-c_d@a.b.") == [AutolinkTest.ln("a.b-c_d@a.b", "mailto:a.b-c_d@a.b"), AutolinkTest.tx(".")]
expect AutolinkTest.none("a.b-c_d@a.b-")
expect AutolinkTest.none("a.b-c_d@a.b_")
expect AutolinkTest.none("foo@bar")
expect AutolinkTest.none("foo@bar.")
expect AutolinkTest.none("@bar.baz")
expect AutolinkTest.none("foo@.baz")
expect AutolinkTest.none("foo@bar..baz")
expect AutolinkTest.items("hello@mail+xyz.example is not, hello+xyz@mail.example is.") == [AutolinkTest.tx("hello@mail+xyz.example is not, "), AutolinkTest.ln("hello+xyz@mail.example", "mailto:hello+xyz@mail.example"), AutolinkTest.tx(" is.")]
expect AutolinkTest.items("mail:a@b.cc") == [AutolinkTest.tx("mail:"), AutolinkTest.ln("a@b.cc", "mailto:a@b.cc")]
expect AutolinkTest.items("x(a@b.cc)") == [AutolinkTest.tx("x("), AutolinkTest.ln("a@b.cc", "mailto:a@b.cc"), AutolinkTest.tx(")")]

# AL8: a `mailto:` or `xmpp:` form is not a link by itself; only the email in it.
expect AutolinkTest.items("xmpp:a@b.cc") == [AutolinkTest.tx("xmpp:"), AutolinkTest.ln("a@b.cc", "mailto:a@b.cc")]
