app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, on_click, on_click_await, on_click_run, on_click_shape, on_click_with, on_file, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Attr
import core.Io
import core.Http
import core.Await

# Concurrent direct-style tasks and the waits of Await (docs 5.3), tested by
# examples/tasks_l3/specs/ and tests/e2e/tasks_l3_test.roc. Many tasks wait at the same time. Each
# one recurses before it waits, so its stack holds many frames, and it checks
# the frames after the waits.
Row : { id : Str, text : Str }

Model : {
	count : I64,
	a : Str,
	b : Str,
	rows : List(Row),
	done : U64,
	bad : U64,
	boom : Str,
	digest : Str,
	file : U32,
	file_hash : Str,
	now : I64,
	url : Str,
	port : Str,
	no_port : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	count: 0,
	a: "",
	b: "",
	rows: ["r0", "r1", "r2", "r3"].map(|id| { id, text: id }),
	done: 0,
	bad: 0,
	boom: "",
	digest: "",
	file: 0,
	file_hash: "",
	now: 0,
	url: "",
	port: "",
	no_port: "",
}

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# One level of the recursion. The task reads it again after its waits.
Frame : { tag : Str, n : U64, sum : U64, total : U64 }

frame : Str, U64 -> Frame
frame = |tag, n| { tag, n, sum: 0, total: n * (n + 1) // 2 }

# Recurse `fr.n` levels, run `wait!` at the bottom and sleep again at level
# `half`, then check each frame. Gives "good of all" frames.
deep! : Await, Frame, U64, (Await => {}) => (U64, U64)
deep! = |aw, fr, half, wait!| {
	(good, all) =
		if fr.n == 0 {
			wait!(aw)
			(0, 0)
		} else {
			deep!(aw, { tag: fr.tag, n: fr.n - 1, sum: fr.sum + fr.n, total: fr.total }, half, wait!)
		}
	if fr.n == half {
		aw.sleep!(30)
	}
	ok = fr.tag.starts_with("task") and fr.sum + fr.n * (fr.n + 1) // 2 == fr.total
	(if (ok) good + 1 else good, all + 1)
}

result : (U64, U64) -> Str
result = |(good, all)| "${good.to_str()}/${all.to_str()}"

# The same recursion in an `Io` task, whose wait is a request (`Http` needs an `Io`, an `Await` has none).
deep_io! : Io(Model), Frame, U64, (Io(Model) => {}) => (U64, U64)
deep_io! = |io, fr, half, wait!| {
	(good, all) =
		if fr.n == 0 {
			wait!(io)
			(0, 0)
		} else {
			deep_io!(io, { tag: fr.tag, n: fr.n - 1, sum: fr.sum + fr.n, total: fr.total }, half, wait!)
		}
	if fr.n == half {
		_ = io.sleep!(30)
	}
	ok = fr.tag.starts_with("task") and fr.sum + fr.n * (fr.n + 1) // 2 == fr.total
	(if (ok) good + 1 else good, all + 1)
}

deep_b! : Io(Model) => Try({}, [Canceled])
deep_b! = |io| {
	got = deep_io!(
		io,
		frame("task-b", 200),
		100,
		|c| {
			_ = Http.get("/after/300").send!(c, Http.as_text)
			{}
		},
	)
	io.write!(|m| { ..m, b: "${result(got)} at ${m.count.to_str()}" })
	Ok({})
}

# Recursion with no end: an allocation in each level, so the canary check runs.
boom! : Await, Frame => U64
boom! = |aw, fr| {
	if fr.n == 0 {
		aw.sleep!(10)
	}
	xs = [fr.n, fr.sum, fr.total]
	r = if (fr.n > 1_000_000_000) 0 else boom!(aw, { ..fr, n: fr.n + 1 })
	r + xs.len()
}

# A task in a row: the write goes to that row, also after it moved.
row_view : View(Row)
row_view =
	el(
		"li",
		[],
		[
			text_of(|r| r.text),
			el("button", [class("fast"), on_click_await(|aw| row_task!(aw, 300))], [text("fast")]),
			el("button", [class("slow"), on_click_await(|aw| row_task!(aw, 900))], [text("slow")]),
		],
	)

row_task! : Await, U64 => (Row -> Row)
row_task! = |aw, ms| {
	got = deep!(aw, frame("task-row", 40), 20, |a| a.sleep!(ms))
	|r| { ..r, text: "${r.id} ${ms.to_str()} ${result(got)}" }
}

# 40 tasks at once, each with its own depth and wait.
many! : Ctx(Model) => {}
many! = |ctx| {
	for k in 0.U64..<40 {
		ctx.spawn!(
			|aw| {
				depth = (k * 7) % 60
				ms = 40 + (k * 37) % 400
				(good, all) = deep!(aw, frame("task-many", depth), depth / 2, |a| a.sleep!(ms))
				ok = good == depth + 1 and all == depth + 1
				|m| { ..m, done: m.done + 1, bad: if (ok) m.bad else m.bad + 1 }
			},
		)
	}
}

out : Str, Str, (Model -> Str) -> View(Model)
out = |id, label, f| el("p", [attr("id", id)], [text(label), text_of(f)])

button : Str, Attr(Model) -> View(Model)
button = |id, handler| el("button", [attr("id", id), handler], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text_of(|m| "count ${m.count.to_str()}")]),
			# Two tasks wait at the same time: a timer and a request.
			button(
				"deep-a",
				on_click_await(
					|aw| {
						got = deep!(aw, frame("task-a", 300), 150, |a| a.sleep!(700))
						|m| { ..m, a: "${result(got)} at ${m.count.to_str()}" }
					},
				),
			),
			button("deep-b", on_click_run(|m| m, deep_b!)),
			out("a", "a: ", |m| m.a),
			out("b", "b: ", |m| m.b),
			button(
				"many",
				on_click_with(
					|m, ctx| {
						many!(ctx)
						m
					},
				),
			),
			out("many-done", "many: ", |m| "${m.done.to_str()} done, ${m.bad.to_str()} bad"),
			button(
				"boom",
				on_click_await(
					|aw| {
						r = boom!(aw, frame("task-boom", 0))
						|m| { ..m, boom: "returned ${r.to_str()}" }
					},
				),
			),
			out("boom-out", "boom: ", |m| m.boom),
			button("drop-r2", on_click_shape(|m| { ..m, rows: m.rows.drop_if(|r| r.id == "r2") })),
			button("reverse", on_click(|m| { ..m, rows: m.rows.rev() })),
			el("ul", [], [each(rows_lens, |r| r.id, row_view)]),
			# The waits of Await.
			button(
				"digest",
				on_click_await(
					|aw| {
						h = aw.digest!(Sha256, "abc".to_utf8())
						|m| { ..m, digest: Ctx.to_hex(h) }
					},
				),
			),
			out("digest-out", "digest: ", |m| m.digest),
			el("input", [attr("id", "file"), attr("type", "file"), on_file(|info, m| { ..m, file: info.id })], []),
			button(
				"hash-file",
				on_click_with(
					|m, ctx| {
						file = m.file
						ctx.spawn!(
							|aw| {
								h = aw.digest_file!(Sha256, file)
								|s| { ..s, file_hash: if (h.is_empty()) "failed" else Ctx.to_hex(h) }
							},
						)
						m
					},
				),
			),
			out("file-hash", "file: ", |m| m.file_hash),
			button(
				"now",
				on_click_await(
					|aw| {
						t = aw.now!()
						|m| { ..m, now: t }
					},
				),
			),
			out("now-out", "now: ", |m| m.now.to_str()),
			button(
				"url",
				on_click_await(
					|aw| {
						u = aw.current_url!()
						|m| { ..m, url: u }
					},
				),
			),
			out("url-out", "url: ", |m| m.url),
			button(
				"port",
				on_click_await(
					|aw| {
						r = aw.port_call!("double", "21")
						none = aw.port_call!("missing", "1")
						|m| { ..m, port: r ?? "no reply", no_port: none ?? "no reply" }
					},
				),
			),
			out("port-out", "port: ", |m| "${m.port} ${m.no_port}"),
		],
	)
