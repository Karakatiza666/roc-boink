import "../../hostlib/test/urls.txt" as table : Str
import core.TestHost
import core.View
import html.Html

## `View.refuses` (URLs and handler texts) against the table that runtime.js and the check host are held to, and the
## refused attribute in a render and on the test host.
UrlTests :: [].{

	## The text of a table's field: `%XX` as the byte.
	decoded : Str -> Str
	decoded = |s| {
		var $out = []
		var $hex = []
		var $left = 0.U64
		for b in s.to_utf8() {
			if $left > 0 {
				$hex = $hex.append(if (b >= 'A') b - 'A' + 10 else b - '0')
				$left = $left - 1
				if $left == 0 {
					$out = $out.append($hex.fold(0.U8, |acc, d| acc * 16 + d))
					$hex = []
				}
			} else if b == '%' {
				$left = 2
			} else {
				$out = $out.append(b)
			}
		}
		Str.from_utf8_lossy($out)
	}
}

rows : List({ want : Str, tag : Str, name : Str, url : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, name] | ["keep" as want, name] => Ok({ want, tag: "b", name, url: "" })
				["refuse" as want, name, url] | ["keep" as want, name, url] => Ok({ want, tag: "b", name, url: UrlTests.decoded(url) })
				["refuse-in", tag, name, url] => Ok({ want: "refuse", tag, name, url: UrlTests.decoded(url) })
				["keep-in", tag, name, url] => Ok({ want: "keep", tag, name, url: UrlTests.decoded(url) })
				_ => Err(NoRow)
			},
	)

expect rows.len() > 140

# The rows `View.refuses` has wrong.
expect rows.keep_if(|r| View.refuses(r.tag, r.name, r.url) != (r.want == "refuse")) == []

# The static render: a hole, a property and a static attribute of each row.
expect rows.keep_if(
	|r| {
		html = Html.render(Html.el("b", [], [Html.el(r.tag, [Html.attr_of(r.name, |u| u)], []), Html.el(r.tag, [Html.prop_of(r.name, |u| u)], []), Html.el(r.tag, [Html.attr(r.name, r.url)], [])]), r.url)
		bare = "<${r.tag}></${r.tag}>"
		(html == "<b>${bare}${bare}${bare}</b>") != (r.want == "refuse")
	},
)
	== []

# A live link whose good URL becomes a refused one loses it, and gets the next good one.
expect {
	view = Html.el("a", [Html.attr_of("href", |m| m), Html.on_input(|v, _| v)], [])
	h = TestHost.start(view, "/a")
	bad = h.fire_on("a", 0, "input", "javascript:a")
	good = bad.fire_on("a", 0, "input", "/b")
	h.html() == "<a href=\"/a\"></a>" and bad.html() == "<a></a>" and bad.lawful() and good.html() == "<a href=\"/b\"></a>" and good.lawful()
}

# The test host has no handler text either, also as a flag.
expect {
	view = Html.el("a", [Html.attr_of("onclick", |m| m), Html.bool_of("ONFOCUS", |_| Bool.True), Html.on_input(|v, _| v)], [])
	h = TestHost.start(view, "a()").fire_on("a", 0, "input", "b()")
	h.html() == "<a></a>" and h.lawful()
}

# An animation of a live link: the URL that it would write goes, and comes back when it is a good one.
expect {
	view = Html.el("animate", [Html.attr_of("values", |m| m), Html.attr_of("attributeName", |_| "href"), Html.on_input(|v, _| v)], [])
	h = TestHost.start(view, "/a;/b")
	bad = h.fire_on("animate", 0, "input", "/a; javascript:b")
	good = bad.fire_on("animate", 0, "input", "0;1")
	h.lawful() and bad.html() == "<animate attributeName=\"href\"></animate>" and bad.lawful() and good.html() == "<animate values=\"0;1\" attributeName=\"href\"></animate>" and good.lawful()
}
