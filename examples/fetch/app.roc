app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_run, text, text_of]
import core.View
import core.Ctx
import core.Http
import core.Codec
import core.Io

# The Joy fetch test app (niclas-ahden/joy) on the block host,
# plus a POST with headers, a request that does not complete, and a timeout.
# The dev server (platforms/web/www/serve.mjs) answers /quote, /echo and /slow.
Model : { state : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { state: "nothing yet" }

shown : Try(Http.Response, Http.Problem) -> Str
shown = |result|
	match result {
		Ok(resp) if resp.status == 200 =>
			match Json.parse(Str.from_utf8_lossy(resp.body)) {
				Ok(lines) => "loaded: ${Str.join_with(lines, "\n")}"
				Err(e) => "error: Failed to decode: ${Str.inspect(e)}"
			}
		Ok(resp) => "error: Request failed with status ${resp.status.to_str()}"
		Err(Timeout) => "error: The request timed out"
		Err(_) => "error: The request never completed"
	}

echoed : Try(Http.Response, Http.Problem) -> Str
echoed = |result|
	match result {
		Ok(resp) => {
			tag = match Http.header_of(resp, "x-echo") {
				Ok(v) => v
				Err(_) => "no header"
			}
			"echo ${resp.status.to_str()}: ${Str.from_utf8_lossy(resp.body)} (${tag})"
		}
		Err(_) => "error"
	}

button : Str, Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, label, task!|
	el("button", [attr("id", id), on_click_run(|_| { state: "loading" }, task!)], [text(label)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("load", "Load", Http.get("/quote").task(Http.response, |r| |_| { state: shown(r) })),
			button("load-missing", "Load a 404", Http.get("/missing/quote").task(Http.response, |r| |_| { state: shown(r) })),
			button("post", "Post", Http.post("/echo").header("x-test", "yes").body(Codec.text, "hello").timeout_ms(0).task(Http.response, |r| |_| { state: echoed(r) })),
			button("unreachable", "No server", Http.get("http://127.0.0.1:1/quote").task(Http.response, |r| |_| { state: shown(r) })),
			button("slow", "Too slow", Http.get("/slow").timeout_ms(100).task(Http.response, |r| |_| { state: shown(r) })),
			el("p", [attr("id", "state")], [text_of(|m| m.state)]),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
