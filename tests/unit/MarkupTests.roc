import "../../hostlib/test/markup.txt" as table : Str
import core.TestHost
import core.View
import UrlTests

## Void and raw text elements against the table that the engine is held to
## (hostlib/test/markup.txt): the static render, and the test host's live DOM and law, with the
## text static and from the model.
MarkupTests :: [].{}

rows : List({ place : Str, tag : Str, text : Str, page : Str })
rows =
	table.split_on("\n").keep_oks(
		|line|
			match line.split_on(" ") {
				[place, tag, text, page] if !place.starts_with("#") => Ok({ place, tag: UrlTests.decoded(tag), text: UrlTests.decoded(text), page: UrlTests.decoded(page) })
				_ => Err(NoRow)
			},
	)

expect rows.len() >= 30

# The element `inner` in the place of a row, and that place's markup around `page`.
placed : Str, View(Str) -> View(Str)
placed = |place, inner|
	match place {
		"svg" => View.node("svg", [], [inner])
		"math" => View.node("math", [], [inner])
		"fo" => View.node("svg", [], [View.node("foreignObject", [], [inner])])
		"mtext" => View.node("math", [], [View.node("mtext", [], [inner])])
		_ => View.node("div", [], [inner])
	}

around : Str, Str -> Str
around = |place, page|
	match place {
		"svg" => "<svg>${page}</svg>"
		"math" => "<math>${page}</math>"
		"fo" => "<svg><foreignObject>${page}</foreignObject></svg>"
		"mtext" => "<math><mtext>${page}</mtext></math>"
		_ => "<div>${page}</div>"
	}

# The static render of each row, its text static and from the model.
expect rows.keep_if(|r| View.render(placed(r.place, View.node(r.tag, [], [View.text(r.text)])), "") != around(r.place, r.page)) == []
expect rows.keep_if(|r| View.render(placed(r.place, View.node(r.tag, [], [View.text_of(|m| m)])), r.text) != around(r.place, r.page)) == []

# The test host: its live DOM prints the same, and the law holds, before and after the
# model changes the text.
expect rows.keep_if(
	|r| {
		h = TestHost.start(placed(r.place, View.node(r.tag, [], [View.text_of(|m| m)])), r.text)
		h.html() != around(r.place, r.page) or !h.lawful()
	},
)
	== []

# A raw text is left out when it would end its element with the text before it.
expect View.render(View.node("style", [], [View.text("a<"), View.text("/STYLE>b")]), "") == "<style>a<</style>"
expect View.render(View.node("script", [], [View.text("a<!"), View.text("-- b")]), "") == "<script>a<!</script>"
