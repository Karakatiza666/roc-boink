app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.View
import core.Ctx

# The Joy fetch test app (niclas-ahden/joy) on the block host,
# plus a POST with headers, a request that does not complete, and a timeout.
# The dev server (platforms/web/www/serve.mjs) answers /quote, /echo and /slow.
Model : { state : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { state: "nothing yet" }

shown : Try(Ctx.Response, Ctx.HttpErr) -> Str
shown = |result|
	match result {
		Ok(resp) if resp.status == 200 =>
			match Json.parse(Str.from_utf8_lossy(resp.body)) {
				Ok(lines) => "loaded: ${Str.join_with(lines, "\n")}"
				Err(e) => "error: Failed to decode: ${Str.inspect(e)}"
			}
		Ok(resp) => "error: Request failed with status ${resp.status.to_str()}"
		Err(HttpErr(Timeout)) => "error: The request timed out"
		Err(HttpErr(NetworkError)) => "error: The request never completed"
	}

echoed : Try(Ctx.Response, Ctx.HttpErr) -> Str
echoed = |result|
	match result {
		Ok(resp) => {
			tag = match resp.headers.find_first(|h| h.name == "x-echo") {
				Ok(h) => h.value
				Err(_) => "no header"
			}
			"echo ${resp.status.to_str()}: ${Str.from_utf8_lossy(resp.body)} (${tag})"
		}
		Err(_) => "error"
	}

button : Str, Str, (Ctx(Model) => {}) -> View(Model)
button = |id, label, start!|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|_, ctx| {
					start!(ctx)
					{ state: "loading" }
				},
			),
		],
		[text(label)],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("load", "Load", |ctx| ctx.get!("/quote", |r| |_| { state: shown(r) })),
			button("load-missing", "Load a 404", |ctx| ctx.get!("/missing/quote", |r| |_| { state: shown(r) })),
			button(
				"post",
				"Post",
				|ctx| ctx.request!({ method: "POST", url: "/echo", headers: [{ name: "x-test", value: "yes" }], body: "hello".to_utf8(), timeout_ms: 0 }, |r| |_| { state: echoed(r) }),
			),
			button("unreachable", "No server", |ctx| ctx.get!("http://127.0.0.1:1/quote", |r| |_| { state: shown(r) })),
			button("slow", "Too slow", |ctx| ctx.request!({ method: "GET", url: "/slow", headers: [], body: [], timeout_ms: 100 }, |r| |_| { state: shown(r) })),
			el("p", [attr("id", "state")], [text_of(|m| m.state)]),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
