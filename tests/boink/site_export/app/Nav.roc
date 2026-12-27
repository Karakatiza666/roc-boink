# The documents of the site.
Nav :: {}.{
	docs : List({ slug : Str, title : Str, text : Str })
	docs = [
		{ slug: "intro", title: "Intro & <start>", text: "The first page of the documents, with a text that is long enough to be a part of its own." },
		{ slug: "loads", title: "Loads", text: "How a page loads its data: a text about loads, which only this document has. SLUGTEXT" },
		{ slug: "a b/ü", title: "Odd", text: "A name with a space." },
	]

	text : Str -> Str
	text = |slug| Nav.docs.find_first(|d| d.slug == slug).map_ok(|d| d.text) ?? "No such document"

	title : Str -> Str
	title = |slug| Nav.docs.find_first(|d| d.slug == slug).map_ok(|d| d.title) ?? "None"
}
