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

# The chunks of a stream (kinds 29 and 30), one write each: 2 is the head, 3 a chunk, 4 the end.
stream! : Io(Model) => Try({}, [Canceled])
stream! = |io| {
	opened = io.op!(29, 0, "GET /stream", [])
	var $go = opened.status == 200
	while $go {
		r = io.op!(30, opened.num, "", [])
		if r.status != 200 or r.num == 4 {
			$go = Bool.False
		} else if r.num == 3 {
			piece = Str.from_utf8(r.body) ?? "?"
			io.write!(|m| { ..m, chunks: m.chunks.append(piece) })
		}
	}
	io.write!(|m| { ..m, log: m.log.append("stream end") })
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
			el("p", [attr("id", "starts")], [text_of(|m| m.starts.to_str())]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ","))]),
			el("p", [attr("id", "chunks")], [text_of(|m| Str.join_with(m.chunks, "|"))]),
		],
	)
