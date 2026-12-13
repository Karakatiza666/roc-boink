app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.Ctx
import core.Http
import core.Io
import core.View

# F5: the stubs of the spec runner for tasks that wait (tests/spec/specs/fetch_stub.scm): a
# response `:after` virtual time, a stream's chunks `:every` so often, and `expect-request`
# on what the app sent. Each task writes a start (a write before its first wait, made once
# although the task runs again when the stub's time comes), then its answer.
Model : { starts : U64, shown : Str, log : List(Str), chunks : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { starts: 0, shown: "", log: [], chunks: [] }

# A GET of `url` that notes its start, then its text.
search! : Str, U64 -> (Io(Model) => Try({}, [Canceled]))
search! = |url, tries|
	|io| {
		io.write!(|m| { ..m, starts: m.starts + 1 })
		match Http.get(url).retry(tries).send!(io, Http.as_text) {
			Ok(t) => io.write!(|m| { ..m, shown: t, log: m.log.append(t) })
			Err(e) => io.write!(|m| { ..m, shown: Http.message(e), log: m.log.append("error") })
		}
		Ok({})
	}

# A POST of a JSON body with a header, noting the status text of its answer.
save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	r = Http.post("/api/users").header("X-Trace", "t1").json({ name: "ann" }).send!(io, Http.empty)
	io.write!(|m| { ..m, log: m.log.append(if (r.is_ok()) "saved" else "failed") })
	Ok({})
}

# F10: the events of a transfer (`Http.open!`), one write each; a chunk "stop" cancels the
# transfer, so the reads after it give the end.
stream! : Io(Model) => Try({}, [Canceled])
stream! = |io| {
	match Http.get("/stream").open!(io) {
		Ok(t) => {
			var $go = Bool.True
			while $go {
				match t.next!({}) {
					Ok(Head(h)) => io.write!(|m| { ..m, log: m.log.append("head ${h.status.to_str()}") })
					Ok(Chunk(c)) => {
						piece = Str.from_utf8_lossy(c)
						io.write!(|m| { ..m, chunks: m.chunks.append(piece) })
						if piece == "stop" {
							t.cancel!({})
						}
					}
					Ok(Sent(_)) => {}
					Ok(End) => {
						$go = Bool.False
					}
					Err(Canceled) => return Err(Canceled)
					Err(HttpErr(_)) => {
						$go = Bool.False
					}
				}
			}
		}
		Err(Canceled) => return Err(Canceled)
		Err(HttpErr(_)) => {}
	}
	io.write!(|m| { ..m, log: m.log.append("stream end") })
	Ok({})
}

# F10: `collect!` reads a whole transfer with its progress (the bytes received after each
# chunk), then the text.
collect! : Io(Model) => Try({}, [Canceled])
collect! = |io| {
	got = match Http.get("/feed").open!(io) {
		Ok(t) => t.collect!(Http.as_text, |p| io.write!(|m| { ..m, log: m.log.append("got ${p.received.to_str()}") }))
		Err(e) => Err(e)
	}
	match got {
		Ok(text) => io.write!(|m| { ..m, shown: text })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, shown: Http.message(e) })
	}
	Ok({})
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!|
	el(
		"button",
		[
			attr("id", id),
			on_click_with(
				|m, ctx| {
					ctx.run!(task!)
					m
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("a", search!("/s/a", 0)),
			button("b", search!("/s/b", 0)),
			button("flaky", search!("/flaky", 1)),
			button("save", save!),
			button("stream", stream!),
			button("collect", collect!),
			el("p", [attr("id", "starts")], [text_of(|m| m.starts.to_str())]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ","))]),
			el("p", [attr("id", "chunks")], [text_of(|m| Str.join_with(m.chunks, "|"))]),
		],
	)
