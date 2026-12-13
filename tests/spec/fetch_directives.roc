app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_run, text, text_of]
import core.Ctx
import core.Http
import core.View

# F3: the web host's `boink-*` directives and answers against serve.mjs
# (tests/spec/specs/fetch_directives.scm): redirect modes on /moved (a 302 to /echo-url),
# the final URL, repeated request headers kept, no directive sent, and the fetch options of
# `boink-init` spread before the explicit ones (a raw `boink-init` header that names a
# method must not replace the request's).
Model : { state : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { state: "nothing yet" }

shown : Try(Http.Response, Http.Problem) -> Str
shown = |r|
	match r {
		Ok(res) => {
			final = if (res.url.ends_with("/echo-url")) "/echo-url" else res.url
			"${res.status.to_str()} [${final}] (${Str.from_utf8_lossy(res.body)})"
		}
		Err(Network(_)) => "network error"
		Err(_) => "other error"
	}

button : Str, Http -> View(Model)
button = |id, req|
	el("button", [attr("id", id), on_click_run(|_| { state: "loading" }, req.task(Http.response, |r| |_| { state: shown(r) }))], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("follow", Http.get("/moved")),
			button("error", Http.get("/moved").redirect(Error)),
			button("manual", Http.get("/moved").redirect(Manual)),
			button("headers", Http.get("/echo-url").header("x-rep", "a").header("x-rep", "b").credentials(Omit).web({ cache: NoStore })),
			button("init", Http.get("/echo-url").header("boink-init", "{\"method\":\"PUT\"}")),
			el("p", [attr("id", "state")], [text_of(|m| m.state)]),
		],
	)
