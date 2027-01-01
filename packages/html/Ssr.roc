import core.Router

## The page around the server's render (server-side rendering, docs/RECIPES.md recipe 3):
## the `#app` element, the flags element and the script tags, and the decoding of the
## request's path and query. Pure Roc, so it runs on any platform. Request data reaches
## the page only through `Html.render` and `Html.head_of` (they escape text and attribute
## values), through the title, which `escape_text` makes safe, and through the flags
## element, which `script_json` makes safe.
Ssr :: [].{

	## The cap on the encoded flags, in bytes. A web server caps the request head (32 KiB
	## in basic-webserver), so only data the server adds can pass it: that is a server
	## error (500).
	flags_limit : U64
	flags_limit = 64 * 1024

	## The flags string, or `FlagsTooBig` with its size.
	check_size : Str -> Try(Str, [FlagsTooBig(U64)])
	check_size = |flags| {
		n = flags.count_utf8_bytes()
		if (n > flags_limit) Err(FlagsTooBig(n)) else Ok(flags)
	}

	## A JSON string literal that is safe in a `<script>` element: every `<` becomes the
	## six characters backslash, u, 0, 0, 3, c, so the text holds no `</script` and no
	## `<!--`. `JSON.parse` in boot.js gives the exact string back.
	script_json : Str -> Str
	script_json = |s| Encoding.Json.to_str(s).replace_each("<", "\\u003c")

	## Text for an element's content: `&`, `<` and `>` become their entities. The title of a
	## page (`Html.title_of`) can hold what the request gave.
	escape_text : Str -> Str
	escape_text = |s| s.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;")

	## The element that the server fills: the page's `#app`, empty, in `dist/index.html`.
	slot : Str
	slot = "<div id=\"app\"></div>"

	## Whether `shell` has the `<title>`, the `</head>` and the `slot` that `page` fills.
	fits : Str -> Bool
	fits = |shell| shell.contains("<title>") and shell.contains("</title>") and shell.contains("</head>") and shell.contains(slot)

	## `shell` with the text of its first `<title>` element replaced by `title` (escaped).
	with_title : Str, Str -> Str
	with_title = |shell, title|
		match shell.split_first("<title>") {
			Ok({ before, after }) =>
				match after.split_first("</title>") {
					Ok({ after: rest, .. }) => "${before}<title>${escape_text(title)}</title>${rest}"
					Err(_) => shell
				}
			Err(_) => shell
		}

	## The page a server sends. `shell` is `dist/index.html` of `boink build` (read it once
	## at start and check it with `fits`: the head with the CSP meta, the preloads and the
	## boot script, and an empty `#app`). `body` is `Html.render` of the model of `flags`,
	## with the hydration markers (`View.render` is the plain print). `title` is
	## `Html.title_of` of the model. `head` is `Html.head_of` of the model, the tags of its
	## `<boink:head>` elements; they go at the end of the shell's `<head>`.
	##
	## `#app` holds the render and nothing else (no whitespace): an extra node is a repair
	## of hydration. The flags element is before it, so no element of the view with the same
	## id takes its place. There is no inline script: the boot of the shell
	## (`_boink/boot.js`) reads the flags element and mounts with `hydrate: true`, so the
	## page runs under the strict `csp`. The server never knows the hashed names of
	## `_boink/`: they are in the shell.
	page : Str, Str, Str, Str, Str -> Str
	page = |shell, body, title, head, flags|
		with_title(shell, title).replace_first("</head>", "${head}</head>").replace_first(slot, "<script type=\"application/json\" id=\"boink-flags\">${script_json(flags)}</script>\n<div id=\"app\">${body}</div>")

	## The Content-Security-Policy of every page: scripts from this origin only, and
	## `wasm-unsafe-eval` for `WebAssembly.compile` of app.wasm.
	csp : Str
	csp = "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'"

	## A request's raw path, percent-decoded (RFC 3986 2.1): `%XX` is a byte, a `%` not
	## followed by two hex digits stays, `+` stays a plus, and bytes that are not UTF-8
	## become U+FFFD. The server and the browser decode with this same function, so both
	## build the same model.
	decode_path : Str -> Str
	decode_path = |path| Router.decode_segment(path)

	## The decoded value of the first `name=value` pair of a raw query (no `?`), or "" when
	## no pair has the name. A query is `application/x-www-form-urlencoded`: `+` is a space.
	decode_query : Str, Str -> Str
	decode_query = |query, name| {
		decode = |s| Router.decode_segment(s.replace_each("+", " "))
		match query.split_on("&").find_first(|pair| decode(pair.split_first("=").map_ok(|p| p.before) ?? pair) == name) {
			Ok(pair) => pair.split_first("=").map_ok(|p| decode(p.after)) ?? ""
			Err(_) => ""
		}
	}
}
