## The page around the server's render: the `#app` element, the flags element and the
## script tags. Request data reaches the page only through `Html.render` and `Html.head_of`
## (they escape text and attribute values), through the title, which `escape_text` makes
## safe, and through the flags element, which `script_json` makes safe.
Shell :: [].{

	## The cap on the encoded flags, in bytes. The request head is capped at 32 KiB by the
	## host, so only data the server adds can pass it: that is a server error (500).
	limit : U64
	limit = 64 * 1024

	## The flags string, or `FlagsTooBig` with its size.
	check_size : Str -> Try(Str, [FlagsTooBig(U64)])
	check_size = |s| {
		n = s.count_utf8_bytes()
		if (n > limit) Err(FlagsTooBig(n)) else Ok(s)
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

	## Whether `html` has the `<title>`, the `</head>` and the `slot` that `page` fills.
	fits : Str -> Bool
	fits = |html| html.contains("<title>") and html.contains("</title>") and html.contains("</head>") and html.contains(slot)

	## `html` with the text of its first `<title>` element replaced by `title` (escaped).
	with_title : Str, Str -> Str
	with_title = |html, title|
		match html.split_first("<title>") {
			Ok({ before, after }) =>
				match after.split_first("</title>") {
					Ok({ after: rest, .. }) => "${before}<title>${escape_text(title)}</title>${rest}"
					Err(_) => html
				}
			Err(_) => html
		}

	## The page: `head` is `Html.head_of` of the model, the tags of its `<boink:head>`
	## elements, which go at the end of the shell's `<head>`; `html` is `dist/index.html` of `boink build` (read once at start: the head with
	## the CSP meta, the preloads and the boot script, and an empty `#app`), `title` is
	## `Html.title_of` of the model (the shell's `<title>`), `body` is `Html.render` of the model
	## of `flags`: the page a server sends, with hydration markers (`View.render` is the plain
	## print), the comment pair of each list, `show`, `switch` and `await`
	## (`<!--boink:each-->` ... `<!--/boink:each-->`), which hydration reads (docs/RECIPES.md
	## recipe 3, "Hydration"). `#app` holds the render and nothing else (no whitespace): an extra
	## node is a repair of hydration. The flags element is before it, so no element of the view
	## with the same id takes its place. No inline script: the boot of the shell (`_boink/boot.js`)
	## reads the flags element and mounts with `hydrate: true`, so the page runs under the strict
	## `csp` below. The server never knows the hashed names of `_boink/`: they are in the shell.
	page : Str, Str, Str, Str, Str -> Str
	page = |html, body, title, head, flags|
		with_title(html, title).replace_first("</head>", "${head}</head>").replace_first(slot, "<script type=\"application/json\" id=\"boink-flags\">${script_json(flags)}</script>\n<div id=\"app\">${body}</div>")

	## The Content-Security-Policy of every page: scripts from this origin only, and
	## `wasm-unsafe-eval` for `WebAssembly.compile` of app.wasm.
	csp : Str
	csp = "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'"
}

attack : Str
attack = "a</script><!--<script>x</SCRIPT>\u(2028)\"q\"\\"

expect !Shell.script_json(attack).contains("<")
expect Shell.script_json("a<b") == "\"a\\u003cb\""
expect Shell.script_json("") == "\"\""
expect Encoding.Json.parse(Shell.script_json(attack)) == Ok(attack)
shell : Str
shell = "<!DOCTYPE html>\n<html lang=\"en\"><head><title>app</title>\n<script type=\"module\" src=\"/_boink/boot.js\"></script>\n</head><body><div id=\"app\"></div></body></html>\n"

page_of : Str, Str, Str -> Str
page_of = |body, title, flags| Shell.page(shell, body, title, "", flags)

expect {
	html = page_of("<p>x</p>", "t", attack)
	flags_element = html.split_first("id=\"boink-flags\">").map_ok(|p| p.after) ?? ""
	inner = flags_element.split_first("</script>").map_ok(|p| p.before) ?? flags_element
	!inner.contains("<") and Encoding.Json.parse(inner) == Ok(attack)
}
expect page_of("<p>x</p>", "t", "").contains("<div id=\"app\"><p>x</p></div>")
# The shell's head stays: its boot script is the one script of the page.
expect page_of("<p>x</p>", "t", "").contains("<script type=\"module\" src=\"/_boink/boot.js\"></script>")
expect Shell.fits(shell) and !Shell.fits("<html></html>") and !Shell.fits(shell.replace_first("<title>", ""))
# The flags element is the first with its id, also when the view has one.
expect {
	(page_of("<p id=\"boink-flags\">x</p>", "t", "f").split_first("id=\"boink-flags\"").map_ok(|p| p.before) ?? "").ends_with("<script type=\"application/json\" ")
}
expect !page_of("<p>x</p>", "t", "").contains("<script>")
expect !page_of("<p>x</p>", "t", "").contains("<script type=\"module\">")
# The head tags are at the end of the head, and the title cannot move them.
expect Shell.page(shell, "<p>x</p>", "</head>", "<meta name=\"a\">\n", "").contains("boot.js\"></script>\n<meta name=\"a\">\n</head><body>")
# The title is escaped, and it is the shell's only title.
expect Shell.escape_text("a&b<c>\"") == "a&amp;b&lt;c&gt;\""
expect page_of("<p>x</p>", "a</title><b>", "").contains("<title>a&lt;/title&gt;&lt;b&gt;</title>")
expect !page_of("<p>x</p>", "T", "").contains("<title>app</title>")
expect Shell.check_size("x".repeat(64 * 1024)) == Ok("x".repeat(64 * 1024))
expect Shell.check_size("x".repeat(64 * 1024 + 1)) == Err(FlagsTooBig(64 * 1024 + 1))
expect Shell.csp.contains("script-src 'self' 'wasm-unsafe-eval'") and !Shell.csp.contains("unsafe-inline")
