app [Context, program] {
	core: "@CORE@",
	html: "@HTML@",
	http: "@HTTP@",
	pf: platform "@WEBSERVER@",
	site: "../lib/main.roc",
}

import pf.Env
import pf.Path
import pf.Server
import pf.Stderr
import http.Response
import html.Html
import site.Page

# The server half: every path outside /static/ answers the page of that path, which carries
# the path as the flags of the browser's model.
Context : {}

program = { init!, respond!, shutdown! }

init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = || {
	match U16.from_str(Env.var_str!("PORT") ?? "") {
		Ok(port) => {
			www = Server.file_root({ id: "www", path: Path.utf8(Env.var_str!("BOINK_WWW") ?? "www") })
			config =
				Server.default_config
					.with_listen({ host: "127.0.0.1", port })
					.with_file_roots([www])
					.with_native_routes({ files: [Server.static_mount({ at: "/static", files: www })], liveness: [], readiness: [] })
			Ok({ config, context: {} })
		}
		Err(_) => {
			Stderr.line!("PORT is not a port number") ?? {}
			Err(Exit(2))
		}
	}
}

page : Str -> Str
page = |path|
	\\<!DOCTYPE html>
	\\<html lang="en"><head><meta charset="utf-8"><title>SSR</title>
	\\<script type="module" src="/static/boot.js"></script>
	\\</head><body><div id="app">${Html.render(Page.view, Page.of_path(path))}</div>
	\\<script type="application/json" id="flags">${Encoding.Json.to_str(path).replace_each("<", "\\u003c")}</script>
	\\</body></html>

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, _context| {
	path =
		match request.target() {
			Resource({ raw_path, .. }) => raw_path
			_ => "/"
		}
	Ok(Server.respond(Response.from_status(200).add_header("Content-Type", "text/html; charset=utf-8").with_body(Str.to_utf8(page(path)))))
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})

expect page("/a/b").contains("<li>a</li><li>b</li>")
expect page("/<").contains("\"/\\u003c\"")
