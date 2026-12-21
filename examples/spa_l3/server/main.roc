app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
}

import pf.Env
import pf.Path
import pf.Server
import pf.Stderr
import http.Response

# The server of the served SPA example (docs/BOINK_CONSOLIDATE.md DP3): no server render.
# BOINK_WWW (default dist) is the directory `boink build` wrote (RT16). The host serves its
# `_boink/` at /_boink/*, with their MIME types: the hashed files (runtime, wasm, add-ons) as
# immutable (a year), and `_boink/boot.js`, the one file whose name does not change, with
# revalidation. respond! answers a GET of a path whose last segment has no "." (a deep link:
# /, /a/b) with dist/index.html, read once at start, under a strict CSP; any other path (a
# missing asset, /nope.js) is 404, and a method other than GET or HEAD 405. HOST (default
# 127.0.0.1; 0.0.0.0 in a container) and PORT (default 8080).
# Build and run: scripts/spa.sh build, scripts/spa.sh serve release <port>.
Context : { index : List(U8) }

program = { init!, respond!, shutdown! }

## The files of `_boink/` that keep their name from build to build, so they are revalidated
## rather than cached for a year: the boot, which names the hashed files.
boot_files : List(Str)
boot_files = ["boot.js"]

## The seconds that the hashed files of `_boink/` may be reused: a year (their names change
## with their content).
immutable_seconds : U32
immutable_seconds = 31536000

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
	index =
		match Path.read_bytes!(Path.utf8("${dir}/index.html")) {
			Ok(bytes) => bytes
			Err(_) => {
				Stderr.line!("cannot read ${dir}/index.html (BOINK_WWW)") ?? {}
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
	Ok({ config, context: { index } })
}

## What a GET of a path gets: index.html for a deep link (the last segment has no "."),
## else nothing (404). `/index.html` is the page too.
route : Str -> [Index, NotFound]
route = |path| {
	last = path.split_on("/").last() ?? ""
	if (path == "/index.html" or !last.contains(".")) Index else NotFound
}

## The Content-Security-Policy of the page (as examples/ssr_l3): scripts from this origin only,
## and `wasm-unsafe-eval` for `WebAssembly.compile` of app.wasm.
csp : Str
csp = "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'"

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, context| {
	path =
		match request.target() {
			Resource({ raw_path, .. }) => raw_path
			_ => ""
		}
	match request.method() {
		GET | HEAD =>
			match route(path) {
				Index =>
					Ok(
						Server.respond(
							Response.from_status(200)
								.add_header("Content-Type", "text/html; charset=utf-8")
								.add_header("Content-Security-Policy", csp)
								.with_body(context.index),
						),
					)
				NotFound => Ok(Server.respond(Response.from_status(404).add_header("Content-Type", "text/plain; charset=utf-8").with_body(Str.to_utf8("not found\n"))))
			}
		_ => Ok(Server.respond(Response.from_status(405).add_header("Allow", "GET, HEAD")))
	}
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})

expect route("/") == Index
expect route("/a/b") == Index
expect route("/a/b/") == Index
expect route("/index.html") == Index
expect route("/nope.js") == NotFound
expect route("/a/app.wasm") == NotFound
expect route("/v1.2/x") == Index
