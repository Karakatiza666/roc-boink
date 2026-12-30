app [Context, program] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
}

import pf.Env
import pf.Path
import pf.Server
import pf.Sleep
import pf.Sqlite
import pf.Stderr
import http.Response
import html.Html
import html.Ssr
import Route
import Routes

# The server half of the SSR example (docs/BOINK_CONSOLIDATE.md DP1, rt-router.md 9). Per
# request: `Route.parse` of the URL gives the status (one `match`: 404 for the catch-all page,
# 308 for a trailing slash, 200 otherwise), the flags string (the URL, the history index and a
# note), the model of that exact string through `Routes.start` (as the browser builds it), a
# guard's redirect (302 to `Route.href` of the verdict), Html.render, and the page (`Ssr.page` of the html package) with
# the title of `Html.title_of`. BOINK_WWW (default dist) is the directory `boink build` wrote
# (RT16): the page is dist/index.html, read once at start (Ssr.page splices the render and
# the flags element into it), and the host serves its `_boink/` at /_boink/*: the hashed files
# (runtime, wasm, add-ons) as immutable (a year), the stable `_boink/boot.js` with revalidation.
# HOST (default 127.0.0.1; 0.0.0.0 in a container) and PORT (default 8080).
# Build and run: scripts/ssr.sh build check|release, scripts/ssr.sh serve <flavor> <port>.
# `/api/greet?name=N` is the API of the page's `{#await}` (DP5): it counts the greetings of
# each name in a SQLite table, and a test reads the count to see that the browser started
# the task once. The table is new at each start, in the file GREETS_DB (default
# `$TMPDIR/boink-ssr-greets-PORT.db`; SQLite's `:memory:` cannot take a journal mode).
Context : { greets : Sqlite.Db, shell : Str }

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
	dir = Env.var_str!("BOINK_WWW") ?? "dist"
	shell =
		match Path.read_utf8!(Path.utf8("${dir}/index.html")) {
			Ok(html) if Ssr.fits(html) => html
			_ => {
				Stderr.line!("${dir}/index.html (BOINK_WWW) is not a page that boink build wrote: it needs a <title> and an empty <div id=\"app\"></div>") ?? {}
				return Err(Exit(2))
			}
		}
	boink = Server.file_root({ id: "boink", path: Path.utf8("${dir}/_boink") })
	boot =
		match boot_files.map_try(|name| Server.relative_file(name).map_ok(|relative| Server.static_file_with_cache({ at: "/_boink/${name}", files: boink, relative, cache: Server.revalidate }))) {
			Ok(routes) => routes
			Err(_) => {
				Stderr.line!("a boot file name is not a relative file") ?? {}
				return Err(Exit(2))
			}
		}
	config =
		Server.default_config
			.with_listen({ host, port })
			.with_file_roots([boink])
			.with_native_routes({ files: boot.append(Server.static_mount_with_cache({ at: "/_boink", files: boink, cache: Server.public_for(immutable_seconds) })), liveness: [], readiness: [] })
	greets =
		match open_greets!(Env.var_str!("GREETS_DB") ?? "${Env.var_str!("TMPDIR") ?? "."}/boink-ssr-greets-${port_text}.db") {
			Ok(db) => db
			Err(e) => {
				Stderr.line!("the greet table: ${Str.inspect(e)}") ?? {}
				return Err(Exit(1))
			}
		}
	Ok({ config, context: { greets, shell } })
}

## The files of `_boink/` that keep their name from build to build, so they are revalidated
## rather than cached for a year: the boot, which names the hashed files.
boot_files : List(Str)
boot_files = ["boot.js"]

## The seconds that the hashed files of `_boink/` may be reused: a year (their names change
## with their content).
immutable_seconds : U32
immutable_seconds = 31536000

## The greet table in the database file `file`, empty.
open_greets! : Str => Try(Sqlite.Db, Sqlite.QueryError)
open_greets! = |file| {
	db = Sqlite.open!({ ..Sqlite.default_config(Path.utf8(file)), synchronous: Normal })?
	Sqlite.execute!({ db, query: "DROP TABLE IF EXISTS greets", params: {} })?
	Sqlite.execute!({ db, query: "CREATE TABLE greets (name TEXT PRIMARY KEY, n INTEGER NOT NULL)", params: {} })?
	Ok(db)
}

## The longest name `/api/greet` takes, in bytes; a longer one is a 400.
name_limit : U64
name_limit = 40

## The time `/api/greet` takes, in ms: a slow back end, so the page shows the pending
## part for a while (a test checks the adopted nodes before the settle).
greet_delay : U64
greet_delay = 500

## The answer of `/api/greet?name=N`, after `greet_delay`: N's greeting count goes up by one.
greet! : Sqlite.Db, Str => Try(Response.Response, [ServerErr(Str)])
greet! = |db, query| {
	name = Ssr.decode_query(query, "name")
	if name.count_utf8_bytes() > name_limit {
		return Ok(text(400, "the name is over ${name_limit.to_str()} bytes\n"))
	}
	Sleep.millis!(greet_delay)
	row : { n : I64 }
	row =
		Sqlite.query!({
			db,
			query: "INSERT INTO greets (name, n) VALUES (:name, 1) ON CONFLICT (name) DO UPDATE SET n = n + 1 RETURNING n",
			params: { name },
			limits: Sqlite.default_query_limits,
		})
			.map_err(|e| ServerErr("greet: ${Str.inspect(e)}"))?
	Ok(text(200, "Hi, ${name}! (greeting ${row.n.to_str()})"))
}

text : U16, Str -> Response.Response
text = |status, body| Response.from_status(status).add_header("Content-Type", "text/plain; charset=utf-8").with_body(Str.to_utf8(body))

## The note the server adds to every request (the flags after the URL and the history
## index, which the root layout's `init` takes). It always holds `</script><!--`, so the
## page's flags element always carries a `<` and the escape of Ssr.script_json is always
## needed.
motd : Str
motd = "Rendered on the server. A note in the flags must not end their element: </script><!--"

## What the server answers a page request: a page with its status, or a redirect.
Reply : [Page(U16, Str), Moved(U16, Str)]

## The path without its trailing slashes (`/` stays).
trim_slashes : Str -> Str
trim_slashes = |path|
	if (path.count_utf8_bytes() > 1 and path.ends_with("/")) trim_slashes(path.drop_suffix("/")) else path

## The answer to a request, from its raw path and query: a 308 for a trailing slash, a 302
## to `Route.href` of a guard's verdict, else the page of `Routes.start` with its status.
reply_for : Str, Str, Str -> Try(Reply, [FlagsTooBig(U64)])
reply_for = |shell, raw_path, raw_query| {
	url = if (raw_query == "") raw_path else "${raw_path}?${raw_query}"
	trimmed = trim_slashes(raw_path)
	if trimmed != raw_path {
		return Ok(Moved(308, if (raw_query == "") trimmed else "${trimmed}?${raw_query}"))
	}
	flags = Ssr.check_size("${url}\n0\n${motd}")?
	model = Routes.start(flags)
	match Routes.verdict(model) {
		Redirect(r) => Ok(Moved(302, Route.href(r)))
		Show => {
			status =
				match Route.parse(url) {
					Path(_) => 404
					_ => 200
				}
			Ok(Page(status, Ssr.page(shell, Html.render(Routes.view, model), Html.title_of(Routes.view, model), Html.head_of(Routes.view, model), flags)))
		}
	}
}

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, context| {
	(path, query) =
		match request.target() {
			Resource({ raw_path, raw_query: Present(q) }) => (raw_path, q)
			Resource({ raw_path, .. }) => (raw_path, "")
			_ => ("/", "")
		}
	match request.method() {
		GET if path == "/api/greet" => Ok(Server.respond(greet!(context.greets, query)?))
		GET | HEAD =>
			match reply_for(context.shell, path, query) {
				Ok(Page(status, page)) =>
					Ok(
						Server.respond(
							Response.from_status(status)
								.add_header("Content-Type", "text/html; charset=utf-8")
								.add_header("Content-Security-Policy", Ssr.csp)
								.with_body(Str.to_utf8(page)),
						),
					)
				Ok(Moved(status, to)) => Ok(Server.respond(Response.from_status(status).add_header("Location", to)))
				Err(FlagsTooBig(n)) => {
					Stderr.line!("${path}: the flags are ${n.to_str()} bytes, over the cap of ${Ssr.flags_limit.to_str()}") ?? {}
					Ok(Server.respond(Response.from_status(500).add_header("Content-Type", "text/plain; charset=utf-8").with_body(Str.to_utf8("flags too big\n"))))
				}
			}
		_ => Ok(Server.respond(Response.from_status(405).add_header("Allow", "GET, HEAD")))
	}
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})

status_of : Try(Reply, [FlagsTooBig(U64)]) -> U16
status_of = |r|
	match r {
		Ok(Page(s, _)) => s
		Ok(Moved(s, _)) => s
		Err(_) => 0
	}

## The shell of the tests: the shape of the dist/index.html that `boink build` writes.
test_shell : Str
test_shell = "<!DOCTYPE html>\n<html lang=\"en\"><head><title>app</title>\n<script type=\"module\" src=\"/_boink/boot.js\"></script>\n</head><body><div id=\"app\"></div></body></html>\n"

reply_of : Str, Str -> Try(Reply, [FlagsTooBig(U64)])
reply_of = |path, query| reply_for(test_shell, path, query)

page_of : Str, Str -> Str
page_of = |path, query|
	match reply_of(path, query) {
		Ok(Page(_, page)) => page
		_ => ""
	}

expect {
	page = page_of("/items/3", "name=%3C/script%3E%22")
	page.contains("<li id=\"item-3\">item 3</li>") and !page.contains("item-4") and page.contains("Hello, &lt;/script&gt;\"!") and page.contains("title=\"&lt;/script&gt;&quot;\"")
}
# The flags element always carries the server's `</script><!--`, escaped.
expect {
	page = page_of("/", "")
	!page.contains("</script><!--") and page.contains("\\u003c/script>\\u003c!--")
}
# The status and the redirects of a request, in one place.
expect status_of(reply_of("/", "")) == 200
expect status_of(reply_of("/items/3", "name=Ada")) == 200
expect status_of(reply_of("/nope", "")) == 404
expect status_of(reply_of("/items/x", "")) == 404
expect reply_of("/items/3/", "name=Ada") == Ok(Moved(308, "/items/3?name=Ada"))
expect reply_of("/items/3//", "") == Ok(Moved(308, "/items/3"))
expect reply_of("/account", "") == Ok(Moved(302, "/login"))
expect status_of(reply_of("/login", "")) == 200
# The shell's title is the page's (`Html.title_of`), escaped.
expect page_of("/items/3", "").contains("<title>Items 3</title>")
expect page_of("/nope", "").contains("<title>Not found</title>")
# The head tags of the page (`Html.head_of`): the page's description replaces the layout's.
expect {
	page = page_of("/items/3", "")
	page.contains("<meta name=\"description\" content=\"3 items, rendered on the server\" data-boink-head>\n</head>") and !page.contains("The SSR example of Boink")
}
expect page_of("/", "").contains("<meta name=\"description\" content=\"The SSR example of Boink\" data-boink-head>\n</head>")
