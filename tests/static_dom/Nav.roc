# The documents. No word of a text in capitals with `ONLYHTML` may be in the wasm: scripts/static-dom.sh
# searches for it.
Nav :: {}.{
	docs : List({ slug : Str, title : Str })
	docs = [
		{ slug: "alpha", title: "Alpha & <first>" },
		{ slug: "beta", title: "Beta" },
		{ slug: "live", title: "Live parts" },
		{ slug: "guide", title: "The guide" },
		{ slug: "gamma", title: "Gamma" },
		{ slug: "delta", title: "Delta" },
		{ slug: "deep", title: "Deep" },
	]

	title : Str -> Str
	title = |slug| Nav.docs.find_first(|d| d.slug == slug).map_ok(|d| d.title) ?? "None"

	note : Str -> Str
	note = |slug| "NOTE ONLYHTML of ${slug}: a text that a function of a module makes from the slug of the page."
}
