app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_run, text, text_of]
import core.Codec
import core.Ctx
import core.Http
import core.Io
import core.View

# F3: the web host's `boink-*` directives and answers against serve.mjs
# (tests/spec/specs/fetch_directives.scm): redirect modes on /moved (a 302 to /echo-url),
# the final URL, repeated request headers kept, no directive sent, and the fetch options of
# `boink-init` spread before the explicit ones (a raw `boink-init` header that names a
# method must not replace the request's).
# F10: the transfers of the add-on stream.js (`Http.open!`): a response stream read event by
# event, `collect!` of it, an upload with its progress, a request stream (`body_stream`).
# `progress` keeps what the last progress report said.
Model : { state : Str, progress : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { state: "nothing yet", progress: "none" }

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
	run_button(id, req.task(Http.response, |r| |m| { ..m, state: shown(r) }))

run_button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
run_button = |id, task!| el("button", [attr("id", id), on_click_run(|_| { state: "loading", progress: "none" }, task!)], [text(id)])

said : Http.Error -> Str
said = |e|
	match e {
		HttpErr(Network(why)) => "network error: ${why}"
		_ => Http.message(e)
	}

# The lines of an NDJSON text, joined by spaces.
words : Str -> Str
words = |t| Str.join_with(t.split_on("\n").keep_if(|l| l != ""), " ")

# The result of a transfer as the state, or a cancel.
show! : Io(Model), Try(Str, Http.Error) => Try({}, [Canceled])
show! = |io, r|
	match r {
		Ok(text) => {
			io.write!(|m| { ..m, state: text })
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, state: said(e) })
			Ok({})
		}
	}

# `lines`: the events of /ndjson (four lines 40 ms apart) read one by one: the head, then
# more than one chunk (they come as the server writes them).
lines! : Io(Model) => Try({}, [Canceled])
lines! = |io| show!(io, read_lines!(io))

read_lines! : Io(Model) => Try(Str, Http.Error)
read_lines! = |io| {
	t = Http.get("/ndjson").open!(io)?
	var $status = 0.U16
	var $chunks = 0.U64
	var $text = ""
	var $go = Bool.True
	while $go {
		match t.next!({})? {
			Head(h) => {
				$status = h.status
			}
			Chunk(c) => {
				$chunks = $chunks + 1
				$text = "${$text}${Str.from_utf8_lossy(c)}"
			}
			Sent(_) => {}
			End => {
				$go = Bool.False
			}
		}
	}
	Ok("${$status.to_str()} ${words($text)} ${if ($chunks > 1) "chunks>1" else "one chunk"}")
}

# `collect`: the whole of /ndjson by `collect!`, and the bytes received at the last report.
collected! : Io(Model) => Try({}, [Canceled])
collected! = |io| show!(io, collect_lines!(io))

collect_lines! : Io(Model) => Try(Str, Http.Error)
collect_lines! = |io| {
	t = Http.get("/ndjson").open!(io)?
	text = t.collect!(Http.as_text, |p| io.write!(|m| { ..m, progress: p.received.to_str() }))?
	Ok("${words(text)} (${io.read!(|m| m.progress)} bytes)")
}

# `upload`: 256 KiB to /count over XHR with its progress: the last `Sent` has the whole body.
upload! : Io(Model) => Try({}, [Canceled])
upload! = |io| show!(io, send_big!(io))

send_big! : Io(Model) => Try(Str, Http.Error)
send_big! = |io| {
	big = List.repeat('x', 262_144)
	t = Http.post("/count").body(Codec.bytes("application/octet-stream"), big).open!(io)?
	report! = |p|
		if p.sent > 0 {
			io.write!(|m| { ..m, progress: "${p.sent.to_str()}/${(p.send_total ?? 0).to_str()}" })
		}
	text = t.collect!(Http.as_text, report!)?
	Ok("${text}, sent ${io.read!(|m| m.progress)}")
}

# `duplex`: a request body written while it is sent (`body_stream`, fetch's `duplex: "half"`),
# echoed by /echo.
duplex! : Io(Model) => Try({}, [Canceled])
duplex! = |io| show!(io, echo!(io).map_ok(|text| "echo ${text}"))

echo! : Io(Model) => Try(Str, Http.Error)
echo! = |io| {
	t = Http.post("/echo").body_stream("text/plain").open!(io)?
	t.write!("ab".to_utf8())?
	t.write!("cd".to_utf8())?
	t.end_body!({})?
	t.collect!(Http.as_text, |_| {})
}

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
			run_button("lines", lines!),
			run_button("collect", collected!),
			run_button("upload", upload!),
			run_button("duplex", duplex!),
			el("p", [attr("id", "state")], [text_of(|m| m.state)]),
		],
	)
