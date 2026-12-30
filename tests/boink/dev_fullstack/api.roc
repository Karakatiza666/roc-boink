app [Context, program] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
}

import pf.Env
import pf.Server
import http.Response

# The server of the calc copy of check.py: it answers each request with its path and the
# environment that boink dev gives it.
Context : { note : Str }

program = { init!, respond!, shutdown! }

init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = || {
	host = Env.var_str!("HOST") ?? "none"
	port = U16.from_str(Env.var_str!("PORT") ?? "") ?? 0
	dev = Env.var_str!("BOINK_DEV") ?? "-"
	www = Env.var_str!("BOINK_WWW") ?? "-"
	hello = Env.var_str!("HELLO") ?? "-"
	secret = Env.var_str!("BOINK_FULLSTACK_SECRET") ?? "-"
	note = "HOST=${host}\nBOINK_DEV=${dev}\nBOINK_WWW=${www}\nHELLO=${hello}\nBOINK_FULLSTACK_SECRET=${secret}"
	Ok({ config: Server.default_config.with_listen({ host, port }), context: { note } })
}

respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |request, context| {
	path =
		match request.target() {
			Resource({ raw_path, .. }) => raw_path
			_ => "/"
		}
	Ok(Server.respond(Response.from_status(200).add_header("Content-Type", "text/plain; charset=utf-8").with_body(Str.to_utf8("api ${path}\n${context.note}\n"))))
}

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _context| Ok({})
