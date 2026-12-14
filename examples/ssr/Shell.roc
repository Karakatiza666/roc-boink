## The page around the server's render: the `#app` element, the flags element and the
## script tags. Request data reaches the page only through `Html.render` (it escapes
## text and attribute values) and through the flags element, which `script_json` makes safe.
Shell :: [].{
	## The cap on the encoded flags, in bytes. The request head is capped at 32 KiB by the
	## host, so only data the server adds can pass it: that is a server error (500).
	limit : U64
	limit = 64 * 1024

	## The flags string, or `FlagsTooBig` with its size.
	check_size : Str -> Try(Str, [FlagsTooBig(U64)])
	check_size = |s| {
		n = s.count_utf8_bytes()
		if n > limit Err(FlagsTooBig(n)) else Ok(s)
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

	## The page: `title` is `Html.title_of` of the model (the shell's `<title>`); `body` is `Html.render` of the model of `flags`: the page a server sends, with
	## hydration markers (`View.render` is the plain print), the comment pair of each list,
	## `show`, `switch` and `await` (`<!--boink:each-->` ... `<!--/boink:each-->`), which hydration
	## reads (docs/RECIPES.md recipe 3, "Hydration"). `#app` holds the render and nothing else (no
	## whitespace): an extra node is a repair of hydration. The flags element
	## is before it, so no element of the view with the same id takes its place. No inline
	## script: boot.js (one per build flavor) reads the flags element and mounts with
	## `hydrate: true`, so the page runs under the strict `csp` below.
	page : Str, Str, Str -> Str
	page = |body, title, flags|
		\\<!DOCTYPE html>
		\\<html lang="en"><head><meta charset="utf-8"><title>${escape_text(title)}</title>
		\\<link rel="modulepreload" href="/static/runtime.js">
		\\<script type="module" src="/static/boot.js"></script>
		\\</head><body><script type="application/json" id="boink-flags">${script_json(flags)}</script>
		\\<div id="app">${body}</div>
		\\</body></html>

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
expect {
	html = Shell.page("<p>x</p>", "t", attack)
	flags_element = html.split_first("id=\"boink-flags\">").map_ok(|p| p.after) ?? ""
	inner = flags_element.split_first("</script>").map_ok(|p| p.before) ?? flags_element
	!inner.contains("<") and Encoding.Json.parse(inner) == Ok(attack)
}
expect Shell.page("<p>x</p>", "t", "").contains("<div id=\"app\"><p>x</p></div>")
# The flags element is the first with its id, also when the view has one.
expect {
	(Shell.page("<p id=\"boink-flags\">x</p>", "t", "f").split_first("id=\"boink-flags\"").map_ok(|p| p.before) ?? "").ends_with("<script type=\"application/json\" ")
}
expect !Shell.page("<p>x</p>", "t", "").contains("<script>")
expect !Shell.page("<p>x</p>", "t", "").contains("<script type=\"module\">")
# The title is escaped.
expect Shell.escape_text("a&b<c>\"") == "a&amp;b&lt;c&gt;\""
expect Shell.page("<p>x</p>", "a</title><b>", "").contains("<title>a&lt;/title&gt;&lt;b&gt;</title>")
expect Shell.check_size("x".repeat(64 * 1024)) == Ok("x".repeat(64 * 1024))
expect Shell.check_size("x".repeat(64 * 1024 + 1)) == Err(FlagsTooBig(64 * 1024 + 1))
expect Shell.csp.contains("script-src 'self' 'wasm-unsafe-eval'") and !Shell.csp.contains("unsafe-inline")
