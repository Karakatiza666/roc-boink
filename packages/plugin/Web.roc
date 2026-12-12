## What a web build of the app writes (RT16): `Web.site` for a directory of files,
## `Web.single` for one HTML file, and the URL path and URL form the app is served with.
## An app's `Build.roc` gives it as the `web` field of its `Build`.
Web :: { shape : [Site, Single], path : Str, base : Str, urls : [Path, Hash] }.{

	## A site: a directory of files, relative to the app directory.
	site : Str -> Web
	site = |path| { shape: Site, path, base: "/", urls: Path }

	## One HTML file with everything inside, relative to the app directory.
	single : Str -> Web
	single = |path| { shape: Single, path, base: "/", urls: Path }

	## The URL path the app is served under (`"/docs"`); the default is `"/"`. It belongs to
	## history URLs: with `urls(Hash)` the document's own path is the base and this is ignored.
	base : Web, Str -> Web
	base = |w, b| { ..w, base: b }

	## History URLs (`/posts/3`, the default) or hash URLs (`#/posts/3`).
	urls : Web, [Path, Hash] -> Web
	urls = |w, u| { ..w, urls: u }

	## The parts as text, for the plugin platform's `web` reply: `shape` is `site` or
	## `single`, `urls` is `path` or `hash`.
	parts : Web -> { shape : Str, path : Str, base : Str, urls : Str }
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
	}
}

expect Web.site("dist").parts() == { shape: "site", path: "dist", base: "/", urls: "path" }
expect Web.single("app.html").urls(Hash).parts() == { shape: "single", path: "app.html", base: "/", urls: "hash" }
expect Web.site("dist").base("/docs").parts().base == "/docs"
