app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]
import core.Ctx
import core.Io
import core.Http
import core.View
import core.Stored
import core.Codec
import core.Lens

# Storage on the web (docs/gpu/DESIGN.md 5.3, kinds 70 to 77 and 82 to 84), tested by
# tests/e2e/storage_test.roc. The counter is a `Stored(U64)` in JSON, the keys of the late
# tasks are plain strings (`Codec.text`).
# - `View.persist` keeps `hits` (MessagePack: base64 text in `localStorage`, kinds 74 and 75)
#   and `theme` (JSON text, kinds 70 and 71). Another tab's change reaches the model through
#   the `storage` subscription, and a problem (a quota, a removed key) is the word in `#note`.
#   `#list`, `#clear` and `#durable` call `stored_keys!`, `clear_stored!` and
#   `durable_storage!` (kinds 73, 76 and 77) from a handler.
# - `#tb`: a task that stores a MessagePack key, reads it back and asks for durable storage
#   (74 and 75 do not wait, 77 does).
# - `#a` and `#b`: two tasks that start at the mount, in one turn. Each reads "n" and
#   writes n + 1. A storage call does not wait, so no task runs between the read and the
#   write of another: they give 1 and 2, and "n" is 2.
# - `#late` (in a `show`) and `#kept`: a task that waits 0.5 s, ignores the wait's
#   answer, then writes its key and ends with `Ok`. The test hides `#late` while it waits:
#   a canceled task writes nothing and settles nothing. `#kept` is not canceled, so its
#   key is written and its part shows.
# - `#ticker` (in the same `show`): a task node that sleeps for a minute. The hide cancels
#   it, and its end writes nothing: the hide is one update (TC3).
# - `io.exclusive!` (ST10): `#inc` runs a task that adds 1 to the key "cnt" 20 times, each a
#   read, a wait of 3 ms and a write inside the lock "cnt": two pages of one browser context
#   that do it give 40, as the lock lets no page read between another's read and write. `#hold`
#   shows a task node that takes the lock "h" and keeps it; `#wait` shows one that takes "h"
#   when it can and says so (`#out` "got"); `#release` and `#unwait` hide them. A task hidden
#   while it holds or waits gives the lock up (the hold belongs to the task).
Model : { shown : Bool, hits : U64, theme : Str, note : Str, out : Str, holding : Bool, waiting : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { shown: Bool.False, hits: 0, theme: "light", note: "", out: "", holding: Bool.False, waiting: Bool.False }

counter : Stored(U64)
counter = Stored.local("n", Codec.json({}))

hits_key : Stored(U64)
hits_key = Stored.local("hits", Codec.msgpack({}))

theme_key : Stored(Str)
theme_key = Stored.local("theme", Codec.json({}))

hits_lens : Lens(Model, U64)
hits_lens = Lens.new(|m| m.hits, |m, f| { ..m, hits: f(m.hits) })

theme_lens : Lens(Model, Str)
theme_lens = Lens.new(|m| m.theme, |m, f| { ..m, theme: f(m.theme) })

# One short word for each problem.
problem : Stored.Problem, Model -> Model
problem = |p, m| {
	word =
		match p {
			Removed => "removed"
			Missing => "missing"
			Invalid(_) => "invalid"
			Quota => "quota"
			Unencodable(_) => "unencodable"
			Failed(_) => "failed"
		}
	{ ..m, note: word }
}

bump! : Str, Io({}) => Try(Str, [Canceled])
bump! = |_k, io| {
	n =
		match io.load!(counter) {
			Ok(v) => v
			Err(Canceled) => return Err(Canceled)
			Err(_) => 0
		}
	_ = io.store!(counter, n + 1)
	Ok((n + 1).to_str())
}

# A MessagePack key through a task: 41 stored and read back, plus one; then the durable answer.
bin! : Str, Io({}) => Try(Str, [Canceled])
bin! = |_k, io| {
	blob : Stored(U64)
	blob = Stored.local("tb", Codec.msgpack({}))
	_ = io.store!(blob, 41)
	got : U64
	got =
		match io.load!(blob) {
			Ok(v) => v + 1
			Err(Canceled) => return Err(Canceled)
			Err(_) => 0
		}
	durable =
		match io.durable_storage!() {
			Ok(d) => if d "durable" else "refused"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "failed"
		}
	Ok("${got.to_str()} ${durable}")
}

# Write `key` after a wait, whatever the wait answered (a canceled task's wait gives
# `Canceled` at once, and this task goes on to the write), and end with `Ok`. A canceled
# task settles nothing, whatever its result (TC3): the host drops its settle.
write_after! : Str, Io({}) => Try(Str, [Canceled])
write_after! = |key, io| {
	_ = Http.get("/after/500").send!(io, Http.as_text)
	_ = io.store!(Stored.local(key, Codec.text), "written")
	Ok(key)
}

cnt_key : Stored(U64)
cnt_key = Stored.local("cnt", Codec.json({}))

# One increment of "cnt" inside the lock, with a wait between the read and the write.
bump_cnt! : Io(Model) => Try({}, [Canceled, Failed(Str)])
bump_cnt! = |io|
	io.exclusive!(
		"cnt",
		|held| {
			n =
				match held.load!(cnt_key) {
					Ok(v) => v
					Err(Canceled) => return Err(Canceled)
					Err(_) => 0
				}
			held.sleep!(3)?
			_ = held.store!(cnt_key, n + 1)
			Ok({})
		},
	)

repeat_cnt! : Io(Model), U64 => Try({}, [Canceled, Failed(Str)])
repeat_cnt! = |io, times| {
	var $result = Ok({})
	for _ in List.repeat({}, times) {
		if ($result.is_ok()) {
			$result = bump_cnt!(io)
		}
	}
	$result
}

inc! : Io(Model) => Try({}, [Canceled, Failed(Str)])
inc! = |io| {
	repeat_cnt!(io, 20)?
	io.write!(|m| { ..m, out: "inc done" })
	Ok({})
}

# Take "h" and keep it until the task goes.
hold! : Io(Model) => Try({}, [Canceled, Failed(Str)])
hold! = |io|
	io.exclusive!(
		"h",
		|held| {
			held.write!(|m| { ..m, out: "holding" })
			held.sleep!(600000)?
			Ok({})
		},
	)

# Take "h" when it is free.
wait_for! : Io(Model) => Try({}, [Canceled, Failed(Str)])
wait_for! = |io|
	io.exclusive!(
		"h",
		|held| {
			held.write!(|m| { ..m, out: "got" })
			Ok({})
		},
	)

shows : Str, Str -> View(Model)
shows = |id, k| el("p", [attr("id", id)], [text(k)])

line : Str, (Model -> Str) -> View(Model)
line = |id, f| el("p", [attr("id", id)], [text_of(f)])

button : Str, Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |id, label, h!| el("button", [attr("id", id), on_click_with(h!)], [text(label)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "show"), on_click(|m| { ..m, shown: Bool.True })], [text("show")]),
			el("button", [attr("id", "hide"), on_click(|m| { ..m, shown: Bool.False })], [text("hide")]),
			View.persist(hits_key, hits_lens, problem),
			View.persist(theme_key, theme_lens, problem),
			line("hits", |m| "hits: ${m.hits.to_str()}"),
			line("theme", |m| "theme: ${m.theme}"),
			line("note", |m| "note: ${m.note}"),
			line("out", |m| m.out),
			button("hit", "Hit", |m, _| { ..m, hits: m.hits + 1 }),
			button("dark", "Dark", |m, _| { ..m, theme: "dark" }),
			button("ok", "Ok", |m, _| { ..m, note: "" }),
			button(
				"list",
				"List",
				|m, ctx| {
					ctx.stored_keys!(Local, |r| |m2| { ..m2, out: "keys: ${Str.join_with(r ?? ["failed"], ",")}" })
					m
				},
			),
			button(
				"clear",
				"Clear",
				|m, ctx| {
					ctx.clear_stored!(Local, |r| |m2| { ..m2, out: if (r.is_ok()) "cleared" else "clear failed" })
					m
				},
			),
			button(
				"durable",
				"Durable",
				|m, ctx| {
					ctx.durable_storage!(|r| |m2| { ..m2, out: if (r.is_ok()) "durable answered" else "durable failed" })
					m
				},
			),
			button(
				"inc",
				"Inc",
				|m, ctx| {
					ctx.run!(inc!)
					m
				},
			),
			button("hold", "Hold", |m, _| { ..m, holding: Bool.True }),
			button("release", "Release", |m, _| { ..m, holding: Bool.False }),
			button("wait", "Wait", |m, _| { ..m, waiting: Bool.True, out: "" }),
			button("unwait", "Unwait", |m, _| { ..m, waiting: Bool.False }),
			Html.show(|m| m.holding, Html.task("hold", hold!)),
			Html.show(|m| m.waiting, Html.task("wait", wait_for!)),
			Html.await(|_| "tb", bin!, text("tb..."), |v| shows("tb", v), |_| text("tb failed")),
			Html.await(|_| "a", bump!, text("a..."), |v| shows("a", v), |_| text("a failed")),
			Html.await(|_| "b", bump!, text("b..."), |v| shows("b", v), |_| text("b failed")),
			Html.show(|m| m.shown, el("section", [], [el("i", [attr("id", "ticker")], [text("tick"), Html.task("tick", |io| io.sleep!(60000))]), Html.await(|_| "late", write_after!, el("i", [attr("id", "late-wait")], [text("late...")]), |v| shows("late", v), |_| text("late failed"))])),
			Html.await(|_| "kept", write_after!, text("kept..."), |v| shows("kept", v), |_| text("kept failed")),
		],
	)
