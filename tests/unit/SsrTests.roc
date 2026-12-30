import core.Router
import html.Ssr

## `Ssr` of the `html` package: the page that a server sends and the decoding of a request.
SsrTests :: [].{}

# A JSON string in a script element: no `<`, and the exact text back.
attack : Str
attack = "a</script><!--<script>x</SCRIPT>\u(2028)\"q\"\\"

expect !Ssr.script_json(attack).contains("<")
expect Ssr.script_json("a<b") == "\"a\\u003cb\""
expect Ssr.script_json("") == "\"\""
expect Encoding.Json.parse(Ssr.script_json(attack)) == Ok(attack)

shell : Str
shell = "<!DOCTYPE html>\n<html lang=\"en\"><head><title>app</title>\n<script type=\"module\" src=\"/_boink/boot.js\"></script>\n</head><body><div id=\"app\"></div></body></html>\n"

page_of : Str, Str, Str -> Str
page_of = |body, title, flags| Ssr.page(shell, body, title, "", flags)

# The whole page: the flags element is before `#app`, and `#app` holds only the render.
expect page_of("<p>x</p>", "T", "f") == "<!DOCTYPE html>\n<html lang=\"en\"><head><title>T</title>\n<script type=\"module\" src=\"/_boink/boot.js\"></script>\n</head><body><script type=\"application/json\" id=\"boink-flags\">\"f\"</script>\n<div id=\"app\"><p>x</p></div></body></html>\n"
expect {
	html = page_of("<p>x</p>", "t", attack)
	flags_element = html.split_first("id=\"boink-flags\">").map_ok(|p| p.after) ?? ""
	inner = flags_element.split_first("</script>").map_ok(|p| p.before) ?? flags_element
	!inner.contains("<") and Encoding.Json.parse(inner) == Ok(attack)
}
# The flags element is the first with its id, also when the view has one.
expect {
	(page_of("<p id=\"boink-flags\">x</p>", "t", "f").split_first("id=\"boink-flags\"").map_ok(|p| p.before) ?? "").ends_with("<script type=\"application/json\" ")
}
# No inline script.
expect !page_of("<p>x</p>", "t", "").contains("<script>")
expect !page_of("<p>x</p>", "t", "").contains("<script type=\"module\">")
# The head tags are at the end of the head, and the title cannot move them.
expect Ssr.page(shell, "<p>x</p>", "</head>", "<meta name=\"a\">\n", "").contains("boot.js\"></script>\n<meta name=\"a\">\n</head><body>")

expect Ssr.escape_text("a&b<c>\"") == "a&amp;b&lt;c&gt;\""
# The title is escaped, and it is the shell's only title.
expect page_of("<p>x</p>", "a</title><b>", "").contains("<title>a&lt;/title&gt;&lt;b&gt;</title>")
expect !page_of("<p>x</p>", "T", "").contains("<title>app</title>")

expect Ssr.fits(shell)
expect !Ssr.fits("")
expect !Ssr.fits(shell.replace_first("<title>", ""))
expect !Ssr.fits(shell.replace_first("</title>", ""))
expect !Ssr.fits(shell.replace_first("</head>", ""))
expect !Ssr.fits(shell.replace_first("<div id=\"app\"></div>", "<div id=\"app\">x</div>"))

expect Ssr.flags_limit == 65536
expect Ssr.check_size("") == Ok("")
expect Ssr.check_size("x".repeat(65536)) == Ok("x".repeat(65536))
expect Ssr.check_size("x".repeat(65537)) == Err(FlagsTooBig(65537))
# The cap is on bytes, not characters.
expect Ssr.check_size("ë".repeat(32769)) == Err(FlagsTooBig(65538))

expect Ssr.csp.contains("script-src 'self' 'wasm-unsafe-eval'") and !Ssr.csp.contains("unsafe-inline")

expect Ssr.decode_path("") == ""
expect Ssr.decode_path("/items/3") == "/items/3"
expect Ssr.decode_path("%3c/b%3E") == "</b>"
expect Ssr.decode_path("%41%42") == "AB"
expect Ssr.decode_path("%zz") == "%zz"
expect Ssr.decode_path("%4") == "%4"
expect Ssr.decode_path("100%") == "100%"
expect Ssr.decode_path("%25%32%35") == "%25"
expect Ssr.decode_path("Zo%C3%AB") == "Zoë"
expect Ssr.decode_path("a%FFb") == "a\u(FFFD)b"
# `+` is a space in a query only.
expect Ssr.decode_path("a+b") == "a+b"

expect Ssr.decode_query("x=1&name=Ada+L%26B&y=2", "name") == "Ada L&B"
expect Ssr.decode_query("name=a+b%2Bc", "name") == "a b+c"
expect Ssr.decode_query("n%61me=%22q%22", "name") == "\"q\""
expect Ssr.decode_query("name=a=b", "name") == "a=b"
expect Ssr.decode_query("name=1&name=2", "name") == "1"
expect Ssr.decode_query("name", "name") == ""
expect Ssr.decode_query("name=", "name") == ""
expect Ssr.decode_query("a=1", "name") == ""
expect Ssr.decode_query("", "name") == ""
# What the page writes into a URL reads back.
expect {
	text = "\"><img> Zoë 100% a+b&c=d"
	Ssr.decode_query("name=${Router.encode_segment(text)}", "name") == text
}
