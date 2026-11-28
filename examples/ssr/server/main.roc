app [Context, program] {
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	site: "../lib/main.roc",
}

import pf.Env
import pf.Path
import pf.Server
import pf.Stderr
import http.Response
import html.Html
import site.Flags
import site.Page
import Route
import Shell

# The server half of the SSR example (docs/BOINK_CONSOLIDATE.md DP1). Per request:
# the flags of the request (Route), their string, the model of that exact string
# through the library's decode (as the browser builds it), Html.render, the page (Shell).
# `/static/*` (runtime.js, boot.js, app.wasm of one build flavor) is served by the host
# from BOINK_WWW. HOST (default 127.0.0.1; 0.0.0.0 in a container) and PORT (default 8080).
# Build and run: scripts/ssr.sh build check|release, scripts/ssr.sh serve <flavor> <port>.
Context : {}

program = { init!, respond!, shutdown! }

init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = || {
	host = Env.var_str!("HOST") ?? "127.0.0.1"
	port_text = Env.var_str!("PORT") ?? "8080"
	port =
		match U16.from_str(port_text) {
			Ok(p) => p
			Err(_) => {
				Stderr.line!("PORT is not a port number: ${port_text}") ?? {}
				return Err(Exit(2))
			}
		}
	www = Server.file_root({ id: "www", path: Path.utf8(Env.var_str!("BOINK_WWW") ?? "www") })
	config =
		Server.default_config
			.with_listen({ host, port })
			.with_file_roots([www])
			.with_native_routes({ files: [Server.static_mount({ at: "/static", files: www })], liveness: [], readiness: [] })
	Ok({ config, context: {} })
}

## The page of a request, from its raw path and query.
page_for : Str, Str -> Try(Str, [FlagsTooBig(U64)])
page_for = |raw_path, raw_query| {
	s = Shell.check_size(Flags.encode(Route.flags(raw_path, raw_query)))?
	model = Page.init(Flags.decode(s))
	Ok(Shell.page(Html.render(Page.view, model), s))
}

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, _context| {
	(path, query) =
		match request.target() {
			Resource({ raw_path, raw_query: Present(q) }) => (raw_path, q)
			Resource({ raw_path, .. }) => (raw_path, "")
			_ => ("/", "")
		}
	match request.method() {
		GET | HEAD =>
			match page_for(path, query) {
				Ok(page) =>
					Ok(
						Server.respond(
							Response.from_status(200)
								.add_header("Content-Type", "text/html; charset=utf-8")
								.add_header("Content-Security-Policy", Shell.csp)
								.with_body(Str.to_utf8(page)),
						),
					)
				Err(FlagsTooBig(n)) => {
					Stderr.line!("${path}: the flags are ${n.to_str()} bytes, over the cap of ${Shell.limit.to_str()}") ?? {}
					Ok(Server.respond(Response.from_status(500).add_header("Content-Type", "text/plain; charset=utf-8").with_body(Str.to_utf8("flags too big\n"))))
				}
			}
		_ => Ok(Server.respond(Response.from_status(405).add_header("Allow", "GET, HEAD")))
	}
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})

expect {
	page = page_for("/items/3", "name=%3C/script%3E%22") ?? ""
	page.contains("<li id=\"item-3\">item 3</li>") and !page.contains("item-4") and page.contains("Hello, &lt;/script&gt;\"!") and page.contains("title=\"&lt;/script&gt;&quot;\"")
}
# The flags element always carries the server's `</script><!--`, escaped.
expect {
	page = page_for("/", "") ?? ""
	!page.contains("</script><!--") and page.contains("\\u003c/script>\\u003c!--")
}
