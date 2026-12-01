import "../../hostlib/test/styles.txt" as table : Str
import core.TestHost
import core.View
import html.Html
import UrlTests

## `View.keeps_style` against the table that the engine is held to (hostlib/engine/style.zig),
## and a refused declaration in a render and on the test host.
StyleTests :: [].{}

rows : List({ want : Str, name : Str, value : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, name] | ["keep" as want, name] => Ok({ want, name: UrlTests.decoded(name), value: "" })
				["refuse" as want, name, value] | ["keep" as want, name, value] => Ok({ want, name: UrlTests.decoded(name), value: UrlTests.decoded(value) })
				_ => Err(NoRow)
			},
	)

expect rows.len() > 300

# The rows `View.keeps_style` has wrong.
expect rows.keep_if(|r| View.keeps_style(r.name, r.value) != (r.want == "keep")) == []

# The static render: a refused declaration goes, the others of the element stay.
expect rows.keep_if(
	|r| {
		html = Html.render(Html.el("b", [Html.style_of("top", |_| "1px"), Html.style_of(r.name, |v| v), Html.style_of("left", |_| "2px")], []), r.value)
		(html == "<b style=\"top: 1px; left: 2px\"></b>") != (r.want == "refuse")
	},
)
	== []

# A live declaration whose good value becomes a refused one goes, and the next good one is back.
# The `style` attribute stays, as on the hosts.
expect {
	view = Html.el("b", [Html.style_of("color", |m| m), Html.on_input(|v, _| v)], [])
	h = TestHost.start(view, "red")
	bad = h.fire_on("b", 0, "input", "red; background: url(/leak)")
	good = bad.fire_on("b", 0, "input", "blue")
	h.html() == "<b style=\"color: red\"></b>" and bad.html() == "<b style=\"\"></b>" and bad.lawful() and good.html() == "<b style=\"color: blue\"></b>" and good.lawful()
}

# The DOM of the test host (`TestHost.dom`) has the declarations of the live page.
expect rows.keep_if(
	|r| {
		h = TestHost.start(Html.el("b", [Html.style_of("top", |_| "1px"), Html.style_of(r.name, |v| v)], []), r.value)
		styles = h.dom().fold(
			[],
			|acc, n| match n {
				El(e) => acc.concat(e.styles)
				_ => acc
			},
		)
		styles != (if (r.want == "keep") [("top", "1px"), (r.name, r.value)] else [("top", "1px")])
	},
)
	== []
