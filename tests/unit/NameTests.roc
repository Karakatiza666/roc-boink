import "../../hostlib/test/names.txt" as table : Str
import core.TestHost
import core.View
import html.Html
import UrlTests

## `View.keeps_tag` and `View.keeps_name` against the table that the engine is held to
## (hostlib/engine/names.zig), and a refused name in a render and on the test host.
NameTests :: [].{}

rows : List({ want : Str, kind : Str, name : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				["refuse" as want, kind] | ["keep" as want, kind] => Ok({ want, kind, name: "" })
				["refuse" as want, kind, name] | ["keep" as want, kind, name] => Ok({ want, kind, name: UrlTests.decoded(name) })
				_ => Err(NoRow)
			},
	)

expect rows.len() > 190

# The rows the two functions have wrong.
expect rows.keep_if(|r| (if (r.kind == "tag") View.keeps_tag(r.name) else View.keeps_name(r.name)) != (r.want == "keep")) == []

# One view of each row: a static attribute, a hole, a property and a flag with the name, or an
# element with it that has an attribute, a hole, a handler and children.
view_of : { want : Str, kind : Str, name : Str } -> View(Str)
view_of = |r|
	if r.kind == "tag" {
		Html.el(r.name, [Html.attr("a", "1"), Html.attr_of("b", |m| m), Html.on_input(|v, _| v)], [Html.text("t"), Html.text_of(|m| m)])
	} else {
		Html.el("b", [Html.attr(r.name, "1"), Html.attr_of(r.name, |m| m), Html.prop_of(r.name, |m| m), Html.bool_of(r.name, |_| Bool.True), Html.on_input(|v, _| v)], [])
	}

want_of : { want : Str, kind : Str, name : Str }, Str -> Str
want_of = |r, m| {
	tag = if (r.want == "keep") r.name else "boink-refused"
	if r.kind == "tag" {
		"<${tag} a=\"1\" b=\"${m}\">t${m}</${tag}>"
	} else if r.want == "keep" {
		"<b ${r.name}=\"1\" ${r.name}=\"${m}\" ${r.name}=\"${m}\" ${r.name}></b>"
	} else {
		"<b></b>"
	}
}

# The static render and the test host, live and after an event on the element.
expect rows.keep_if(|r| Html.render(view_of(r), "x") != want_of(r, "x")) == []
expect rows.keep_if(
	|r| {
		h = TestHost.start(view_of(r), "x")
		next = if (r.want == "keep") h else h.fire_on(if (r.kind == "attr") "b" else "boink-refused", 0, "input", "y")
		h.html() != want_of(r, "x") or !h.lawful() or next.html() != want_of(r, if (r.want == "keep") "x" else "y") or !next.lawful()
	},
)
	== []

# The native law prints the same names: the engine of every host with a DOM refuses them.
expect View.render_in(View.el("p><img", [Static("x\"", "a")], []), {}, [], Bool.True) == "<boink-refused></boink-refused>"

# The hole of a refused name is not mounted: the test host evaluates it neither at the start nor
# in an update, and its DOM has no property of the name.
expect rows.keep_if(
	|r|
		r.kind == "attr" and {
			h = TestHost.start(Html.el("b", [Html.attr_of(r.name, |m| m), Html.prop_of(r.name, |m| m), Html.bool_of(r.name, |_| Bool.True), Html.on_input(|v, _| v)], []), "x")
			props = h.dom().fold(
				[],
				|acc, n| match n {
					El(e) => acc.concat(e.props)
					_ => acc
				},
			)
			want = if (r.want == "keep") 3 else 0
			h.evals() != want or h.fire_on("b", 0, "input", "y").evals() != want or props != (if (r.want == "keep") [r.name, r.name] else [])
		},
)
	== []

# What an element with a refused tag may have is what `boink-refused` may have: it is no animation.
expect Html.render(Html.el("x y:animate", [Html.attr_of("to", |m| m)], []), "javascript:1") == "<boink-refused to=\"javascript:1\"></boink-refused>"
expect Html.render(Html.el("y:animate", [Html.attr_of("to", |m| m)], []), "javascript:1") == "<y:animate></y:animate>"
