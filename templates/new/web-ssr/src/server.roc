app [Context, program] {
	pf: platform "{{basic-webserver}}",
	core: "{{roc-boink-core}}",
	html: "{{roc-boink-html}}",
	http: "{{http}}",
}

import pf.Env
import pf.Path
import pf.Server
import pf.Stderr
import http.Response
import html.Html
import html.Ssr
import Route
import Routes

# The server half: for each page request it renders the views of routes/ to HTML, and the
# browser takes those nodes over. It reads HOST, PORT and BOINK_WWW (the folder that
# `boink build` writes, default dist). `boink dev` sets all three.
Context : { shell : Str }

program = { init!, respond!, shutdown! }

# The files of the site that are not pages. Add the files of www/ that the pages name.
site_files : List(Str)
site_files = ["favicon.svg", "favicon.ico"]

init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = || {
	dir = Env.var_str!("BOINK_WWW") ?? "dist"
	shell =
		match Path.read_utf8!(Path.utf8("${dir}/index.html")) {
			Ok(html) if Ssr.fits(html) => html
			_ => {
				Stderr.line!("${dir}/index.html is not a page that `boink build` wrote (BOINK_WWW)") ?? {}
				return Err(Exit(2))
			}
		}
	port =
		match U16.from_str(Env.var_str!("PORT") ?? "8080") {
			Ok(p) => p
			Err(_) => {
				Stderr.line!("PORT is not a port number") ?? {}
				return Err(Exit(2))
			}
		}
	site = Server.file_root({ id: "site", path: Path.utf8(dir) })
	boink = Server.file_root({ id: "boink", path: Path.utf8("${dir}/_boink") })
	# boot.js keeps its name from build to build, so it is checked again each time. The other
	# files of _boink/ have a hash in their names, so they are kept for a year.
	files =
		site_files.map(|name| ("/${name}", site, name, Server.revalidate))
			.append(("/_boink/boot.js", boink, "boot.js", Server.revalidate))
	routes =
		files.map_try(|(at, root, name, cache)| Server.relative_file(name).map_ok(|relative| Server.static_file_with_cache({ at, files: root, relative, cache })))
			.map_err(|_| Exit(2))?
	config =
		Server.default_config
			.with_listen({ host: Env.var_str!("HOST") ?? "127.0.0.1", port })
			.with_file_roots([site, boink])
			.with_native_routes({ files: routes.append(Server.static_mount_with_cache({ at: "/_boink", files: boink, cache: Server.public_for(31536000) })), liveness: [], readiness: [] })
	Ok({ config, context: { shell } })
}

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, context| {
	url =
		match request.target() {
			Resource({ raw_path, raw_query: Present(q) }) => "${raw_path}?${q}"
			Resource({ raw_path, .. }) => raw_path
			_ => "/"
		}
	match request.method() {
		GET | HEAD => Ok(Server.respond(page(context.shell, url)))
		_ => Ok(Server.respond(Response.from_status(405).add_header("Allow", "GET, HEAD")))
	}
}

# The answer for the page of `url`: 404 for the not-found page, 302 when a guard sends the
# visitor to another route.
page : Str, Str -> Response.Response
page = |shell, url| {
	# The flags that the browser reads from the page: line 1 the URL, line 2 the history index.
	flags = "${url}\n0"
	if Ssr.check_size(flags).is_err() {
		return Response.from_status(414)
	}
	model = Routes.start(flags)
	match Routes.verdict(model) {
		Redirect(to) => Response.from_status(302).add_header("Location", Route.href(to))
		Show => {
			status =
				match Route.parse(url) {
					Path(_) => 404
					_ => 200
				}
			html = Ssr.page(shell, Html.render(Routes.view, model), Html.title_of(Routes.view, model), Html.head_of(Routes.view, model), flags)
			Response.from_status(status)
				.add_header("Content-Type", "text/html; charset=utf-8")
				.add_header("Content-Security-Policy", Ssr.csp)
				.with_body(Str.to_utf8(html))
		}
	}
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})
