## What a web build of the app writes (RT16): `Web.site` for a directory of files,
## `Web.single` for one HTML file, and the URL path and URL form the app is served with.
## An app's `Build.roc` gives it as the `web` field of its `Build`.
Web :: { shape : [Site, Single], path : Str, base : Str, urls : [Path, Hash], exports : [No, Yes(Str)] }.{

	## A site: a directory of files, relative to the app directory.
	site : Str -> Web
	site = |path| { shape: Site, path, base: "/", urls: Path, exports: No }

	## One HTML file with everything inside, relative to the app directory.
	single : Str -> Web
	single = |path| { shape: Single, path, base: "/", urls: Path, exports: No }

	## The URL path the app is served under (`"/docs"`); the default is `"/"`. It belongs to
	## history URLs: with `urls(Hash)` the document's own path is the base and this is ignored.
	base : Web, Str -> Web
	base = |w, b| { ..w, base: b }

	## History URLs (`/posts/3`, the default) or hash URLs (`#/posts/3`).
	urls : Web, [Path, Hash] -> Web
	urls = |w, u| { ..w, urls: u }

	## Static export: `boink build` renders each page into its HTML file. The pages are the
	## routes with no parameter, and the values of `pages` of a page with one. `origin`
	## (`"https://me.github.io"`) is where the site is, with no path: with it each rendered page
	## has a canonical link, and the site has a `sitemap.xml`.
	##
	## ```roc
	## Web.site("dist").base("/docs").export({ origin: "https://me.github.io" })
	## ```
	export : Web, { origin ?: Str } -> Web
	export = |w, o| {
		origin =
			match o.?origin {
				Ok(text) => text
				Err(MissingField) => ""
			}
		{ ..w, exports: Yes(origin) }
	}

	## The parts as text, for the plugin platform's `web` reply: `shape` is `site` or
	## `single`, `urls` is `path` or `hash`, and `origin` is `""` when `export` has none.
	parts : Web -> { shape : Str, path : Str, base : Str, urls : Str, exports : Bool, origin : Str }
	parts = |w| {
		shape: match w.shape {
			Site => "site"
			Single => "single"
		},
		path: w.path,
		base: w.base,
		urls: match w.urls {
			Path => "path"
			Hash => "hash"
		},
		exports: w.exports != No,
		origin: match w.exports {
			No => ""
			Yes(origin) => origin
		},
	}
}

expect Web.site("dist").parts() == { shape: "site", path: "dist", base: "/", urls: "path", exports: Bool.False, origin: "" }
expect Web.single("app.html").urls(Hash).parts() == { shape: "single", path: "app.html", base: "/", urls: "hash", exports: Bool.False, origin: "" }
expect Web.site("dist").base("/docs").parts().base == "/docs"
expect {
	p = Web.site("dist").export({}).parts()
	p.exports and p.origin == ""
}
expect Web.site("dist").export({ origin: "https://a.b" }).base("/x").parts().origin == "https://a.b"
