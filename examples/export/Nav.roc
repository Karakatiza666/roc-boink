# The pages of the documentation: the menu, the titles, the descriptions, and the values of
# `pages` in routes/docs/[slug]/Page.boink. To add a page, add its Markdown file in content/,
# a row here and a `{:case}` in that Page.boink.
Nav :: {}.{
	docs : List({ slug : Str, title : Str, about : Str })
	docs = [
		{ slug: "start", title: "Get started", about: "How to build the example and look at what it writes." },
		{ slug: "writing", title: "Writing pages", about: "Pages are Markdown files in the folder content." },
		{ slug: "live", title: "A live page", about: "A component with a button in the middle of a text." },
	]

	title : Str -> Str
	title = |slug| Nav.docs.find_first(|d| d.slug == slug).map_ok(|d| d.title) ?? "No such page"

	about : Str -> Str
	about = |slug| Nav.docs.find_first(|d| d.slug == slug).map_ok(|d| d.about) ?? "There is no page with this name."
}
