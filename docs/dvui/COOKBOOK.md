# Cookbook

Recipes for desktop apps. Each one is a complete app that type-checks against this checkout (`tools/roc/roc check`). Each one is cut down from an example in `examples/dvui/`, and the example has more. The header paths assume that the file is in `examples/dvui/`.

| Recipe | Example |
|---|---|
| [Many requests at once, each shown as it arrives](#many-requests-at-once-each-shown-as-it-arrives) | `dashboard.roc` |
| [Search as you type (debounce and cancel)](#search-as-you-type-debounce-and-cancel) | `search.roc` |
| [A queue with at most N at once](#a-queue-with-at-most-n-at-once) | `uploads.roc` |
| [Per-field server checks, then a submit that waits](#per-field-server-checks-then-a-submit-that-waits) | `checks.roc` |
| [A WebSocket with reconnect and backoff](#a-websocket-with-reconnect-and-backoff) | `chat.roc`, `ticker.roc` |
| [A CLI tool: stdin to HTTP to stdout](#a-cli-tool-stdin-to-http-to-stdout) | `lines.roc`, `stdio.roc` |
| [Layout: rows, columns, grids](#layout-rows-columns-grids) | `widgets.roc`, `tests/dvui/apps/flexgrid.roc` |
| [Styling with CSS: `class`, `style`, `stylesheet`](#styling-with-css-class-style-stylesheet) | `tests/dvui/apps/todos_css.roc` |
| [Styling with Tailwind](#styling-with-tailwind) | `tailwind/todos.roc` |
| [Styling: `Style`, `styled`, themes (typed props, deprecated)](#styling-style-styled-themes) | `todos.roc`, `signup.roc` |
| [Components with lenses: `focus`, `each`, filtered lists](#components-with-lenses-focus-each-filtered-lists) | `todos.roc`, `tests/dvui/apps/lists.roc` |
| [Shared state](#shared-state) | `ticker.roc` |
| [Files, other programs, the clipboard](#files-other-programs-the-clipboard) | `notes.roc` |
| [Timers that do not drift, debounce, throttle](#timers-that-do-not-drift-debounce-throttle) | `notes.roc` |
| [Errors the user sees](#errors-the-user-sees) | `notes.roc` |
| [A library gets a narrower `Io`](#a-library-gets-a-narrower-io) | `tests/dvui/apps/fsprobe.roc` |
| [Testing a task](#testing-a-task) | `search.roc`, `search.test.txt` |

Which tool to use for an effect:

| You want | Use |
|---|---|
| Work that follows the model (load while X, run while the status is `Running`) | a task node: `Dvui.task`, `Dvui.effect`; a cached load by key: `View.load` on a `Loaded` cache |
| Work that the user starts | `Dvui.on_click_run`, `on_submit_run`, `on_click_latest`, `on_input_latest` |
| A start that depends on the model, or a cancel | `Dvui.on_click_with(\|m, ctx\| ...)` with `ctx.run!`, `ctx.latest!`, `ctx.cancel!` |
| Several things at once inside a task | `pf.Task`: `spawn!`/`await!`, `all!`, `race!`, `timeout!`, `scope!` |

The first three rows are the same on the web: `Html.task`, `effect`, `View.load`, the four `Html.on_*_run`/`on_*_latest` handlers and `Html.on_click_with` take the same arguments ([docs/GUIDE.md](../GUIDE.md#tasks)). `pf.Task` and `pf.WebSocket` are on the web too, with the same API.

## Many requests at once, each shown as it arrives

Five sources load at once. Each panel shows as soon as its source answers, and a total shows when all have answered. "Reload" cancels the running round, requests and all.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Args
import pf.Task

Panel : { url : Str, text : Str }

Model : { panels : List(Panel), total : Str, round : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	base = Args.first_or(args, "https://stats.example.com")
	{ panels: ["eu", "us", "asia"].map(|r| { url: "${base}/${r}", text: "..." }), total: "", round: 0 }
}

## One source with its own deadline. It writes its own panel and returns
## `Ok` even when it failed, so one failure costs one panel, not the round.
panel! : Io(Model), Str => Try(U64, [Canceled])
panel! = |io, url| {
	(text, count) =
		match Task.timeout!(io, 5_000, |c| Http.get(url).send!(c, Http.as_text)) {
			Ok(body) =>
				match U64.from_str(body.trim()) {
					Ok(n) => (n.to_str(), n)
					Err(_) => ("not a number", 0)
				}
			Err(Canceled) => return Err(Canceled)
			Err(TimedOut) => ("timed out", 0)
			Err(other) => ("failed: ${Str.inspect(other)}", 0)
		}
	io.write!(|m| { ..m, panels: m.panels.map(|p| if (p.url == url) { ..p, text } else p) })
	Ok(count)
}

load_all! : Io(Model) => Try({}, [Canceled])
load_all! = |io| {
	io.write!(|m| { ..m, panels: m.panels.map(|p| { ..p, text: "..." }), total: "loading..." })
	urls = io.read!(|m| m.panels.map(|p| p.url))
	counts = Task.all!(io, urls.map(|url| |c| panel!(c, url)))?
	io.write!(|m| { ..m, total: "total: ${counts.fold(0, |a, b| a + b).to_str()}" })
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Dashboard")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# A new round cancels the running one, requests and all.
					Dvui.effect(|m| m.round.to_str(), |_, io| load_all!(io)),
					Dvui.button([Dvui.on_click(|m| { ..m, round: m.round + 1 })], [Dvui.text("Reload")]),
					Dvui.lines(|m| m.panels.map(|p| "${p.url}: ${p.text}")),
					Dvui.text_of(|m| m.total),
				],
			),
		],
	)
```

- `Task.all!` runs its children at once and gives their results in order. **Its first error cancels the others.** For partial results, each child writes its own part and returns `Ok` even when it failed (`panel!` returns `Ok(0)`).
- `Task.timeout!(io, ms, child!)` gives `Err(TimedOut)` after `ms`, and cancels the child and its request.
- `effect(|m| m.round.to_str(), ...)` restarts the task whenever the key changes. That is all "Reload" needs.
- To call a list of closures yourself, use `for` or `List.fold`, not `List.map` (a Roc miscompile on some nightlies, see [TROUBLESHOOTING.md](TROUBLESHOOTING.md#roc-compiler-bugs)). Building the list with `map`, as here, is fine.
- `Task.race!(io, [a!, b!])`: the first child to end wins, and the others are canceled (`mirrors.roc`).

## Search as you type (debounce and cancel)

There are two ways: declarative (an `effect` keyed by the query) and imperative (a handler that restarts a task under a key, and a Stop button).

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Remote
import core.View
import dvui.Dvui
import pf.Args

SearchErr : Http.Error

Model : { api : Str, query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { api: Args.first_or(args, "https://search.example.com"), query: "", hits: Idle, other: "", other_hits: [] }

## The sleep is the debounce: a newer query cancels this task in it.
search! : Str, Io(Model) => Try(List(Str), SearchErr)
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		api = io.read!(|m| m.api)
		body = Http.get("${api}/?q=${q}").send!(io, Http.as_text)?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

## The hits follow the query: a new query cancels the running search, so a stale answer never lands.
hits_of! : Str, Io(Model) => Try({}, [Canceled])
hits_of! = |q, io| {
	io.write!(|m| { ..m, hits: Loading })
	match search!(q, io) {
		Ok(v) => io.write!(|m| { ..m, hits: Ready(v) })
		Err(Canceled) => {}
		Err(err) => io.write!(|m| { ..m, hits: Failed(err) })
	}
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Search")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Declarative: the hits are a task node keyed by the query.
					Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|s, m| { ..m, query: s })]),
					Dvui.effect(|m| m.query, hits_of!),
					Dvui.text_of(|m| Str.inspect(m.hits)),
					# Imperative: each key restarts the task under the key "search".
					Dvui.text_input([
						Dvui.value_of(|m| m.other),
						Dvui.on_input_latest(
							"search",
							|s, m| { ..m, other: s },
							|s, io| {
								hits = search!(s, io)?
								io.write!(|m| { ..m, other_hits: hits })
								Ok({})
							},
						),
					]),
					Dvui.button(
						[
							Dvui.on_click_with(
								|m, ctx| {
									ctx.cancel!("search")
									m
								},
							),
						],
						[Dvui.text("Stop")],
					),
					Dvui.lines(|m| m.other_hits),
				],
			),
		],
	)
```

- The debounce is the `io.sleep!(250)?` at the start of the task. A new query cancels the old task. If the old task is still sleeping, its request never goes out. If its request is out, the request is aborted. A canceled task cannot write, so a stale response never lands.
- `on_input_latest(key, pending, task!)` writes `pending` on every key and restarts the task under `key`. `ctx.cancel!(key)` stops it. Keys are per list item (or per top level): two rows can use the same key without clashing.

## A queue with at most N at once

The status of a row is the program. A row runs while its status is `Running`. A 5-line `slots!` task promotes the oldest `Queued` row while fewer than 3 run. Cancel, retry and remove are plain writes, and the tasks follow them.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Lens
import core.View
import dvui.Dvui

Status : [Queued, Running, Done, Failed(Str), Canceled]

Job : { url : Str, status : Status }

Model : { jobs : List(Job), next : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { jobs: [], next: 0 }

## At most 3 at once: whenever a slot is free and a job waits, promote the
## oldest `Queued`. `when!` sleeps until a write makes its function `Ok`.
slots! : Io(Model) => Try({}, [Canceled])
slots! = |io| {
	while True {
		io.when!(|m| if (m.jobs.count_if(|j| j.status == Running) < 3 and m.jobs.any(|j| j.status == Queued)) Ok({}) else Err(Full))?
		io.write!(|m| { ..m, jobs: start_first(m.jobs) })
	}
}

start_first : List(Job) -> List(Job)
start_first = |jobs|
	match jobs.find_first_index(|j| j.status == Queued) {
		Ok(i) => jobs.update(i, |j| { ..j, status: Running }) ?? jobs
		Err(_) => jobs
	}

## One row's work. Its `Io` is the row: no id in the writes. The defer frees
## the slot if the task is canceled or crashes while `Running`.
run_job! : Io(Job) => Try({}, [Canceled])
run_job! = |io| {
	io.defer!(|j| if (j.status == Running) { ..j, status: Failed("stopped") } else j)
	url = io.read!(|j| j.url)
	next =
		match Http.put(url).send!(io, Http.response) {
			Ok(r) if r.status < 300 => Done
			Ok(r) => Failed("HTTP ${r.status.to_str()}")
			Err(Canceled) => return Err(Canceled)
			Err(e) => Failed(Str.inspect(e))
		}
	io.write!(|j| { ..j, status: next })
	Ok({})
}

row : View(Job)
row =
	Dvui.row(
		[Dvui.gap(8)],
		[
			Dvui.text_of(|j| "${j.url} ${Str.inspect(j.status)}"),
			Dvui.button([Dvui.on_click(|j| { ..j, status: Queued })], [Dvui.text("Retry")]),
			# The task runs while the row is Running: cancel, retry and remove are writes.
			Dvui.show(|j| j.status == Running, Dvui.task("job", run_job!)),
		],
	)

jobs_lens : Lens(Model, List(Job))
jobs_lens = Lens.new(|m| m.jobs, |m, f| { ..m, jobs: f(m.jobs) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Queue")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("slots", slots!),
					Dvui.button(
						[Dvui.on_click(|m| { ..m, next: m.next + 1, jobs: m.jobs.append({ url: "https://up.example.com/f${m.next.to_str()}", status: Queued }) })],
						[Dvui.text("Add")],
					),
					Dvui.button(
						[Dvui.on_click(|m| { ..m, jobs: m.jobs.map(|j| if (j.status == Queued or j.status == Running) { ..j, status: Canceled } else j) })],
						[Dvui.text("Cancel all")],
					),
					Dvui.each(jobs_lens, |j| j.url, row),
				],
			),
		],
	)
```

- `Dvui.show(|j| j.status == Running, Dvui.task("job", run_job!))` inside the `each` row: the task runs while the row is `Running`. "Cancel all" writes `Canceled`, the `show` hides, and the task is canceled.
- The row's task gets `Io(Job)`, the row itself. Its writes need no id and no lookup. If the row is removed, its task ends.
- `io.defer!` resets `Running` however the task ends, so a canceled or crashed task never holds a slot.
- `io.when!(f)` waits until `f(model)` is `Ok`. It checks again after each write to the model, and it does not poll.

## Per-field server checks, then a submit that waits

A field is checked while its state is `Checking`, by a task keyed by the field's value. Typing writes `Unchecked`, which ends a stale check. Blur and submit only write `Checking`. Submit then waits until no field is checking.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Lens
import core.View
import dvui.Dvui

Check : [Unchecked, Checking, Valid, Invalid(Str)]

Field : { name : Str, value : Str, check : Check }

Model : { api : Str, fields : List(Field), submit : [Idle, Waiting, Posting, Sent, Error(Str)] }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	api: "https://api.example.com",
	fields: ["username", "email"].map(|name| { name, value: "", check: Unchecked }),
	submit: Idle,
}

## Ask for a check: an empty field is invalid at once.
ask : Field -> Field
ask = |f|
	if f.check != Unchecked {
		f
	} else if f.value.trim() == "" {
		{ ..f, check: Invalid("required") }
	} else {
		{ ..f, check: Checking }
	}

## A field's server check. It runs while the field is `Checking`, keyed by
## the value: typing writes `Unchecked`, which ends a stale check.
check! : Str, Io(Field) => Try({}, [Canceled])
check! = |value, io| {
	name = io.read!(|f| f.name)
	verdict =
		match Http.get("https://api.example.com/validate/${name}?v=${value}").send!(io, Http.as_text) {
			Ok("ok") => Valid
			Ok(why) => Invalid(why)
			Err(Canceled) => return Err(Canceled)
			Err(e) => Invalid("could not check: ${Str.inspect(e)}")
		}
	io.write!(|f| { ..f, check: verdict })
	Ok({})
}

## Submit waits for the checks it asked for, then posts if all are valid.
submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	io.defer!(|m| if (m.submit == Waiting or m.submit == Posting) { ..m, submit: Idle } else m)
	fields = io.when!(|m| if (m.fields.any(|f| f.check == Checking)) Err(Pending) else Ok(m.fields))?
	if fields.all(|f| f.check == Valid) {
		io.write!(|m| { ..m, submit: Posting })
		api = io.read!(|m| m.api)
		body = Str.join_with(fields.map(|f| "${f.name}=${f.value}"), "&")
		next =
			match Http.post("${api}/signup").body(Codec.bytes("application/x-www-form-urlencoded"), body.to_utf8()).send!(io, Http.response) {
				Ok(r) if r.status < 300 => Sent
				Ok(r) => Error("HTTP ${r.status.to_str()}")
				Err(Canceled) => return Err(Canceled)
				Err(e) => Error(Str.inspect(e))
			}
		io.write!(|m| { ..m, submit: next })
	}
	Ok({})
}

## Start the submit only when none runs; ask every field first.
on_submit! : Model, Ctx(Model) => Model
on_submit! = |m, ctx|
	match m.submit {
		Waiting | Posting => m
		_ => {
			ctx.run!(submit!)
			{ ..m, submit: Waiting, fields: m.fields.map(ask) }
		}
	}

field_view : View(Field)
field_view =
	Dvui.row(
		[Dvui.gap(8)],
		[
			Dvui.text_input([
				Dvui.value_of(|f| f.value),
				Dvui.on_input(|t, f| { ..f, value: t, check: Unchecked }),
				Dvui.on_focus(|focused, f| if (focused) f else ask(f)),
			]),
			Dvui.text_of(|f| Str.inspect(f.check)),
			Dvui.show(|f| f.check == Checking, Dvui.effect(|f| f.value, check!)),
		],
	)

fields_lens : Lens(Model, List(Field))
fields_lens = Lens.new(|m| m.fields, |m, f| { ..m, fields: f(m.fields) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Sign up")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.each(fields_lens, |f| f.name, field_view),
					Dvui.button([Dvui.on_click_with(on_submit!)], [Dvui.text("Submit")]),
					Dvui.text_of(|m| Str.inspect(m.submit)),
				],
			),
		],
	)
```

- `Dvui.effect(|f| f.value, check!)` in the row: a new value is a new key, so the old check is canceled by data. There is no key name to manage.
- `submit!` waits for the checks with `io.when!`, then posts. Its `defer!` puts the button back to `Idle` if the submit is canceled.
- `on_click_with` + `ctx.run!` starts the task only in some states. Use `on_click_run` when every click starts it.

## A WebSocket with reconnect and backoff

The socket is a task node for the life of the screen. Each connection is one `Task.scope!`: the connection, its helper tasks and its defers end with it. A `sync!` child follows the model with `when!` and sends what changed, so "connect" and "the user joined a room" are one code path. The model holds no connection handle.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Args
import pf.Task
import pf.WebSocket

Model : { url : Str, status : Str, messages : List(Str), wanted : List(Str), draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { url: Args.first_or(args, "wss://chat.example.com/ws"), status: "connecting", messages: [], wanted: ["general"], draft: "" }

## Keep the socket open for the life of the node. One `Task.scope!` per
## connection: the connection, its helpers and its defer end with it.
## Reconnect after 0.5 s, doubling up to 30 s; reset after a good session.
socket! : Io(Model) => Try({}, [Canceled])
socket! = |io| {
	url = io.read!(|m| m.url)
	var $backoff = 500.U64
	while True {
		ended = Task.scope!(
			io,
			|s| {
				s.defer!(|m| { ..m, status: "offline" })
				match WebSocket.connect!(s, { url: url }) {
					Ok(opened) => {
						s.write!(|m| { ..m, status: "online" })
						_sync = Task.spawn!(s, |c| sync!(c, opened.conn))
						Ended(pump!(s, opened.conn))
					}
					Err(e) => NotOpened(e)
				}
			},
		)
		match ended {
			Ended(Canceled) | NotOpened(Canceled) => return Err(Canceled)
			Ended(_) => {
				$backoff = 500
			}
			NotOpened(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = ($backoff * 2).min(30_000)
	}
}

## Receive until the connection ends; give how it ended.
pump! : Io(Model), WebSocket.Conn => WebSocket.Error
pump! = |io, conn| {
	while True {
		match conn.receive!() {
			Ok((_, Text(text))) => io.write!(|m| { ..m, messages: m.messages.append(text) })
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

## Follow the model for the life of one connection: send "join"/"leave"
## for the rooms the user added or removed. No handle is kept in the model.
sync! : Io(Model), WebSocket.Conn => Try({}, [Canceled])
sync! = |io, conn| {
	var $joined = []
	while True {
		have = $joined
		wanted = io.when!(|m| if (m.wanted == have) Err(Same) else Ok(m.wanted))?
		for r in have.drop_if(|r| wanted.contains(r)) {
			_ = conn.send!(Text("leave ${r}"))
		}
		for r in wanted.drop_if(|r| have.contains(r)) {
			_ = conn.send!(Text("join ${r}"))
		}
		$joined = wanted
	}
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Socket")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("socket", socket!),
					Dvui.text_of(|m| "${m.status}, rooms: ${Str.join_with(m.wanted, ", ")}"),
					Dvui.text_input([
						Dvui.placeholder("join a room"),
						Dvui.value_of(|m| m.draft),
						Dvui.on_input(|v, m| { ..m, draft: v }),
						Dvui.on_submit(|r, m| if (r == "" or m.wanted.contains(r)) m else { ..m, wanted: m.wanted.append(r), draft: "" }),
					]),
					Dvui.lines(|m| m.messages),
				],
			),
		],
	)
```

- `WebSocket.connect!` belongs to the current scope. When `Task.scope!` returns, the connection closes (code 1001) and `sync!` is canceled.
- `conn.receive!()` waits, so call it in a task. `conn.send!` never waits, and it also works in a handler (`chat.roc` sends from a handler with a connection that it keeps in the model), but then the handle goes stale when its owner ends.
- An `Err(Canceled)` from `connect!` or the session means that the node went: return it. Any other end is a reason to reconnect.
- A REST snapshot and live updates race after a resubscribe. Fill from the snapshot only where no live value has arrived yet (`ticker.roc`'s `fill`).
- Name `ws.Ws` types (`Ws.Error`, `Ws.Message`) only when you need them. Then add the `ws:` package URL from `platforms/dvui/main.roc` to your header (`chat.roc` does).

## A CLI tool: stdin to HTTP to stdout

The program reads a URL per line from stdin, keeps at most 8 requests in flight, prints the results in input order and exits. The window is optional.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Task

Model : { read : U64, done : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { read: 0, done: 0 }

## One URL: its status line (a failure is a line too).
fetch! : Io(Model), Str => Try(Str, [Canceled])
fetch! = |io, url| {
	r = Http.get(url).send!(io, Http.response)
	io.write!(|m| { ..m, done: m.done + 1 })
	match r {
		Ok(res) => Ok("${res.status.to_str()} ${url}")
		Err(Canceled) => Err(Canceled)
		Err(HttpErr(e)) => Ok("ERR ${url} ${Str.inspect(e)}")
	}
}

## A URL per stdin line, at most 8 in flight, output in input order, then exit.
main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	var $flight = []
	var $more = True
	while $more or !$flight.is_empty() {
		if $flight.len() >= 8 or !$more {
			match $flight {
				[oldest, .. as rest] => {
					io.print!(oldest.await!()?)
					$flight = rest
				}
				[] => {}
			}
		} else {
			match io.read_line!() {
				Ok(line) if line.trim() == "" => {}
				Ok(line) => {
					$flight = $flight.append(Task.spawn!(io, |c| fetch!(c, line.trim())))
					io.write!(|m| { ..m, read: m.read + 1 })
				}
				Err(Eof) => {
					$more = False
				}
				Err(Canceled) => return Err(Canceled)
			}
		}
	}
	io.exit!(0)
	Ok({})
}

## The window is optional: `--boink-run` runs the same app with no window.
view : View(Model)
view =
	Dvui.window(
		[Dvui.title("fetch"), Dvui.size(320, 100)],
		[
			Dvui.column(
				[Dvui.pad(16)],
				[
					Dvui.task("main", main!),
					Dvui.text_of(|m| "read ${m.read.to_str()}, done ${m.done.to_str()}"),
				],
			),
		],
	)
```

```sh
tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/fetch.roc < urls.txt   # with a progress window
zig-out/dvui/fetch --boink-run < urls.txt > out.txt                                   # headless
```

- `Task.spawn!` starts a child, and `fut.await!()` waits for its result. A child belongs to the scope that started it: when `main!` ends, unawaited children are canceled.
- `io.exit!(0)` cancels every task, flushes stdout and stderr, and quits. `print!` never waits. Lines keep their order across tasks.
- `while $more or !$flight.is_empty()`: the loop condition includes the drain, so the last 8 results are printed.

## Layout: rows, columns, grids

Layout is CSS flexbox and grid (CONCEPTS.md, "Layout", has the full mapping). The typed containers are flex and grid boxes whose items sit at the start of the cross axis; say where you want stretching:

```roc
Dvui.column(
	[Dvui.pad(8), Dvui.gap(8), Dvui.width(Fill)],      # padding: 8px; gap: 8px; full width in its parent
	[
		Dvui.row(
			[Dvui.gap(8), Dvui.align(Center)],          # align-items: center
			[
				Dvui.label([Dvui.width(Fill)], [Dvui.text("Name")]),   # flex: 1 1 auto: the free space
				Dvui.button([], [Dvui.text("Edit")]),
			],
		),
		Dvui.row([Dvui.equal({}), Dvui.gap(8)], [ok, cancel]),    # flex: 1 1 0 each: two equal buttons
		Dvui.grid_cols([Px(120), Fill, Fit], [Dvui.gap(6)], cells), # grid-template-columns: 120px 1fr auto
	],
)
```

The same in CSS, from a stylesheet (`Dvui.stylesheet(sheet)`) and classes, lays out the same way, except that a box whose `display` your CSS sets stretches its items (`align-items: normal`), as in a browser:

```css
.page { display: flex; flex-direction: column; padding: 8px; gap: 8px }
.bar { display: flex; gap: 8px; align-items: center }
.bar > .name { flex: 1 }
.form { display: grid; grid-template-columns: 120px 1fr auto; gap: 6px }
.badge { position: absolute; top: 4px; right: 4px }
```

- Sizes: `Px(n)` and CSS lengths are the border box; `Pct(n)` and `%` are of the parent's content box; `calc(100% - 20px)` works.
- Text wraps only with `wrap(Words)` (`white-space: normal`); its height follows the width it gets.
- `tests/dvui/apps/flexgrid.roc` exercises grow, shrink and basis, wrapping, grid areas and spans, `absolute`, percentages and a culled 10,000-row list; its script `tests/dvui/scripts/flexgrid.scm` checks the boxes.
- The old DVUI layout (`Dvui.layout(Dvui)`, `BOINK_LAYOUT=dvui`) is deprecated; TROUBLESHOOTING.md, "The layout changed", lists what differs.

## Styling with CSS: `class`, `style`, `stylesheet`

The host has a CSS engine (docs/gpu/styling-css.md, milestone M1). A window carries stylesheets, widgets carry classes, and `Dvui.style("...")` adds inline declarations. This is the todos example with its look written as CSS. It produces the same pixels as the typed version: the test goldens are byte for byte the same. A box whose `display` comes from your CSS lays out as in a browser, so `.bar` would stretch the button to the entry's height; `align-items: flex-start` keeps the typed row's look.

```roc
## Theme roles are custom properties (`--boink-<role>`): a theme switch needs no restyle.
sheet : Str
sheet =
	\\.bar { display: flex; gap: 8px; align-items: flex-start }
	\\.bar > text_input { flex: 1 }
	\\scroll { flex: 1 }
	\\.list { gap: 4px }
	\\.todo { gap: 8px; align-items: center; padding: 4px 8px; border-radius: 4px }
	\\.todo:hover { background: var(--boink-primary-weak) }
	\\.todo > label { flex: 1; white-space: normal }
	\\.footer { color: var(--boink-text-muted) }

view : View(Model)
view =
	Dvui.window(
		[Dvui.stylesheet(sheet), Dvui.title("Todos"), Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light)],
		[
			Dvui.column(
				[Dvui.style("padding: 16px; gap: 8px; background: var(--boink-surface)")],
				[
					Dvui.row([Dvui.class("bar")], [Dvui.text_input([Dvui.id("new")]), Dvui.button([Dvui.id("theme")], [Dvui.text("Theme")])]),
					Dvui.scroll(Vertical, [], [Dvui.column([Dvui.class("list")], [Dvui.each(todos_lens, |t| t.id, item)])]),
					Dvui.label([Dvui.class("footer")], [Dvui.text_of(|m| "${left(m).to_str()} left")]),
				],
			),
		],
	)

item : View(Todo)
item = Dvui.row([Dvui.class("todo")], [Dvui.checkbox([Dvui.checked_of(|t| t.done)], []), Dvui.label([], [Dvui.text_of(|t| t.title)])])
```

- **Selectors** are our tags (`row`, `label`, `text_input`, `scroll`) or the HTML names for them (`div`, `span`, `p`, `input`, `button`, `img`, `ul`/`li`), plus classes, ids, attributes, `:hover`/`:active`/`:focus`/`:disabled`/`:checked`, `:first-child`/`:last-child`/`:nth-child()`, `:not`/`:is`/`:where`, and all four combinators. `:has()` parses but matches nothing yet (a check line).
- **Inline CSS**: `Dvui.style("...")` takes a string literal, also with interpolation (`"width: ${w}px"`). It ranks above every sheet rule, and a sheet's `!important` ranks above it. From the model: `Dvui.style_of(|t| if t.done "text-decoration: line-through" else "")`. Inline CSS is declarations only, so no `{ }`.
- **Classes from the model**: `Dvui.class_of(|t| if t.done "done" else "")` restyles the node, and its subtree too when a sheet uses that class on an ancestor.
- **Stylesheets** apply per window, in order. For a dev loop, `Dvui.stylesheet_of(|m| m.css)` re-parses a sheet that changes in the model. For a file, embed it: `import "app.css" as app_css : Str`.
- **Supported**: `@media` (width, height, `prefers-color-scheme`, `prefers-reduced-motion`, range syntax), `@layer`, `@supports`, `@property`, nesting, custom properties with `var()`, `calc()`/`min()`/`max()`/`clamp()`, and colours as hex, named, `rgb`/`hsl`/`hwb`, `oklab`/`oklch`. The paint properties are background, color, border, radius, box-shadow (the first shadow), opacity, font, text-align, text-decoration and `visibility`. The box, flex and grid properties are laid out as in a browser (CONCEPTS.md, "Layout"): `display` (flex, grid, block, none), padding, margins, borders, sizes with `%` and `calc()`, min/max, `box-sizing`, `aspect-ratio`, `flex-*`, `gap`, the `align-*`/`justify-*` properties, `position: absolute` with insets, and grid templates, areas and placement. Under `:hover` and the other state pseudo-classes, the paint changes are sampled: a hover runs no restyle.
- **Check lines** (on stderr, and checked by test scripts) fire only when unsupported CSS wins on a node, such as `letter-spacing` or a per-side border, or when a Tailwind-like class (`p-4`, `hover:bg-x`) appears in no stylesheet. Each fires once. Plain hook classes such as `todo` never do.
- **Debugging**: the script command `cascade SEL` prints a node's winning declarations with `sheet:line:col`, which is the devtools Computed pane.

## Styling with Tailwind

Tailwind v4's classes work through the same CSS engine as any stylesheet (docs/gpu/styling-css.md, milestone M2): Tailwind's own CLI turns the classes in your `.roc` files into a plain CSS file, the app compiles that file in, and the host parses and cascades it like the CSS above. Nothing in the host knows about Tailwind. The example is `examples/dvui/tailwind_l3/` (`todos.roc`, `app.css`, the generated `tw.css`, and `todos.html`, the same classes on a web page).

**1. The Tailwind input**, `app.css` next to the app:

```css
@import "tailwindcss" source(none);
@import "../../../packages/dvui/boink.css";   /* the theme bridge */
@source "./";                                       /* scan this directory's .roc files */
@custom-variant dark (&:where(.dark, .dark *));     /* optional: `dark:` from a class */
```

`boink.css` (in `packages/dvui/`) maps Tailwind colours to the window theme's roles, which the host writes on every window as `--boink-*` variables: `bg-surface`, `bg-surface-subtle`, `text-text`, `text-muted`, `border-border`, `ring-focus`, `bg-primary`, `text-on-primary`, `bg-primary-weak`, `hover:bg-primary-hover`, `text-danger`, and the rest (the file lists them). They follow `theme`, `theme_of` and `theme_auto` with no rebuild. Opacity modifiers work on them too (`bg-primary/10`). Tailwind's own palette (`bg-slate-50`, `text-red-600`) is there as well. The preset also sets the browser's default text size (16px), so `text-sm` is 14px next to 16px text, as on the web.

**2. Generate `tw.css`** with the pinned Tailwind CLI (v4.3.5, MIT, one executable, no Node). In this checkout, `scripts/tailwind.sh` downloads it on first use into `tools/tailwind/` and checks its SHA-256:

```sh
scripts/tailwind.sh -i examples/dvui/tailwind_l3/app.css -o examples/dvui/tailwind_l3/tw.css
zig build tailwind          # the same for every Tailwind example
zig build tailwind-check    # fails when a checked-in tw.css is stale
```

`roc build` has no pre-build hook, so run the CLI before `roc build` (a Makefile line, or by hand after a class change). The release SDK ships the same script as `scripts/tailwind.sh`. Only apps that use Tailwind need it, and the generated CSS is checked in, so a plain `roc build` needs nothing extra.

**3. Compile it in and use the classes** (excerpt of `examples/dvui/tailwind_l3/todos.roc`):

```roc
import "tw.css" as tw : Str

view =
	Dvui.window([Dvui.stylesheet(tw), Dvui.class_of(|m| if (m.dark) "dark" else ""), Dvui.theme_of(..)], [
		Dvui.column([Dvui.class("flex flex-col flex-1 p-4 gap-2 bg-surface")], [
			Dvui.button([Dvui.class("px-3 py-1 rounded-md bg-primary text-on-primary font-bold shadow-sm hover:bg-primary-hover")], [Dvui.text("Theme")]),
			# A literal `if` choosing between whole class strings: the scanner sees both.
			Dvui.label([Dvui.class_of(|t| if (t.done) "flex-1 line-through text-muted" else "flex-1 text-text")], [Dvui.text_of(|t| t.title)]),
		]),
	])
```

**The dev loop** (hot reload, no restart, the model survives): run Tailwind in watch mode, and have the app follow the file in dev runs.

```sh
scripts/tailwind.sh -i examples/dvui/tailwind_l3/app.css -o examples/dvui/tailwind_l3/tw.css --watch &
./todos --live-css=examples/dvui/tailwind_l3/tw.css
```

The app keeps the sheet in its model (`Dvui.stylesheet_of(|m| m.css)`, the compiled-in `tw` by default) and a task follows the file: `Dvui.effect(|m| m.live_css, live_css!)`, where `live_css!` calls `File.follow_text!(io, path, |css, c| { c.write!(|m| { ..m, css }); Ok({}) })`. Every save of a `.roc` file makes Tailwind rewrite `tw.css`, and the window restyles: a parse and a cascade of the window, about a millisecond.

**Dynamic classes.** Tailwind finds classes by scanning the source text, so it only sees whole class names. `"bg-${color}-500"` is never seen and gets no CSS. Write every name in full (a literal `if` or `match` that picks between complete strings), or list the family in `app.css`: `@source inline("bg-{red,green,amber}-500");` (brace expansion works). A class that looks like a Tailwind utility (`p-4`, `hover:bg-x`, anything with `:` or `[`) and is in no stylesheet of its window is a check line (`class "bg-teal-450" on <row#n12> is in no stylesheet`), so a missed name shows up in every test run. Plain hook classes (`todo`, `group`, `dark`) never do.

**What works, and what is reported.** Tailwind's output needs `@layer`, `@property` initial values, nesting, `@supports`, range media (`md:`, `max-md:`), `:where`/`:is`/`:not`, oklch and `color-mix()`, logical properties and `calc(infinity * 1px)`: all are in the engine. Utilities for spacing, sizes, flex, text, colours (the palette, opacity modifiers, arbitrary values), borders, radii, opacity, shadows, rings, `transition-*`, `cursor-*`, `hover:`, `active:`, `focus:`, `disabled:`, `checked:`, `group-hover:`, `peer-checked:`, `dark:`, breakpoints and `accent-*` (the checked colour of a checkbox) map to the widgets. Check lines name what the desktop cannot draw yet, once each, when it wins on a node: font weights other than 400 and 700, `tracking-*`, `uppercase`, transforms, gradients, `backdrop-*`, `animate-*`, `line-clamp-*`, dashed borders, per-side borders (`border-b-2`, `divide-y`), and shadow layers of different colours (a ring next to a shadow). Layout utilities (`flex`, `grid grid-cols-3`, `m-4`, `absolute inset-0`, `w-1/2`, `basis-*`) are laid out as in a browser: a `flex` or `grid` box stretches its items, as Chromium does. A checkbox, slider or toggle keeps its own look, as an `<input>` does in a browser: `bg-*` and `border-*` do not apply to it, `accent-*` does. `::placeholder` and `::selection` styles match nothing yet.

## Styling: `Style`, `styled`, themes

**Deprecated** (CSS M1): the typed look props (`bg`, `fg`, `pad`, `radius`, `border`, `shadow`, `opacity`, `font_size`, `weight`, `hover`/`pressed`/`focused`/`disabled`, `styled`) and `Style`'s typed fields still work. They now pass through the CSS engine as inline declarations. They will be removed in a later release, so write new code with `class` and a stylesheet, or with `Dvui.style("...")`. Themes (`theme`, `theme_of`, `Theme`) are not deprecated.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import dvui.Dvui
import dvui.Prop
import dvui.Style
import dvui.Theme

Model : { dark : Bool, busy : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { dark: False, busy: False }

## A `Style` is plain data: a constant, shared by any widget kinds.
card : Style
card = Style.new.pad(16).gap(8).radius(8).bg(Token(SurfaceSubtle)).border(1, Token(Border))

## Per status: the host keeps hover, press, focus and disabled; no handler runs.
primary : Style.Status -> Style
primary = |st|
	Style.new
		.radius(6)
		.pad_xy(12, 6)
		.fg(if st.disabled Token(TextMuted) else Token(PrimaryText))
		.bg(
			if st.disabled
				Token(Control)
			else if st.pressed
				Token(PrimaryStrong)
			else if st.hovered
				Token(PrimaryWeak)
			else
				Token(Primary),
		)

## A reusable prop for any clickable widget (a button or a container).
toggle_dark : {} -> Prop(Model, w) where [w.Dvui.Clickable]
toggle_dark = |{}| Dvui.on_click(|m| { ..m, dark: !m.dark })

## A brand theme from seeds; every role (PrimaryWeak, Border, ...) is derived.
brand : Theme
brand = { background: 0xfbfaf6, text: 0x1f1c17, primary: 0x9b4a32, extra: [("chart", 0x2864dc)] }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Styles"), Dvui.theme_of(|m| if (m.dark) Theme.dark else brand)],
		[
			Dvui.column(
				[Dvui.style(card)],
				[
					Dvui.label([Dvui.font_size(18), Dvui.weight(Bold)], [Dvui.text("Settings")]),
					# Props chain: one prop.
					Dvui.label([Dvui.fg(Token(Custom("chart"))).font_size(12)], [Dvui.text("custom token")]),
					Dvui.button([Dvui.styled(primary), toggle_dark({})], [Dvui.text("Dark mode")]),
					Dvui.button([Dvui.styled(primary), Dvui.disabled_of(|m| m.busy)], [Dvui.text("Save")]),
					Dvui.row([Dvui.style(card), Dvui.hover(Dvui.bg(Token(PrimaryWeak))), toggle_dark({})], [Dvui.text("a clickable card")]),
				],
			),
		],
	)
```

- Props are typed by the widget. `Dvui.on_slide` on a button, or `Dvui.gap` on a label, is a compile error that names the widget and the missing capability ([TROUBLESHOOTING.md](TROUBLESHOOTING.md#typed-props)).
- A `Prop` value is fixed to one widget kind by its first use. To share a look, share a `Style` (plain data) or write a function such as `toggle_dark`, with `where [w.Dvui.Clickable]` or `w.Dvui.Styleable`.
- Props chain: `Dvui.pad(8).gap(4).bg(0x2864dc)` is one prop. `Prop.all([..])` groups several.
- Colors: a hex literal (`0x2864dc`), `Rgb(..)`, `Rgba(..)`, a theme role `Token(Primary)` (checked by the compiler), or `Default`. `Token(Custom("chart"))` names a theme's `extra` color.
- `Dvui.styled(f)` samples `f` at build time for the base, hover, focused, pressed and disabled states. The host switches between them with no Roc call. In a state, only `bg`, `fg` and `border` apply.
- A theme is six seed colors, and every role is derived from them. `Theme.light` and `Theme.dark` are built in. `theme_of(|m| ...)` switches the theme with one hole.

## Components with lenses: `focus`, `each`, filtered lists

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import dvui.Dvui

## A component: a namespace with its state type, its actions and its view.
## It knows nothing about the model it is mounted in.
Stepper :: [].{
	State : { value : I64, step : I64 }

	init : I64 -> Stepper.State
	init = |step| { value: 0, step }

	ui : View(Stepper.State)
	ui =
		Dvui.row(
			[Dvui.gap(8)],
			[
				Dvui.button([Dvui.on_click(|c| { ..c, value: c.value - c.step })], [Dvui.text("-")]),
				Dvui.text_of(|c| c.value.to_str()),
				Dvui.button([Dvui.on_click(|c| { ..c, value: c.value + c.step })], [Dvui.text("+")]),
			],
		)
}

Chore : { id : Str, title : Str, done : Bool }

Model : { left : Stepper.State, right : Stepper.State, tasks : List(Chore), only_open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	left: Stepper.init(1),
	right: Stepper.init(10),
	tasks: [{ id: "a", title: "write docs", done: False }, { id: "b", title: "ship", done: True }],
	only_open: False,
}

left_lens : Lens(Model, Stepper.State)
left_lens = Lens.new(|m| m.left, |m, f| { ..m, left: f(m.left) })

right_lens : Lens(Model, Stepper.State)
right_lens = Lens.new(|m| m.right, |m, f| { ..m, right: f(m.right) })

## A stored list: plain `Dvui.each`.
tasks_lens : Lens(Model, List(Chore))
tasks_lens = Lens.new(|m| m.tasks, |m, f| { ..m, tasks: f(m.tasks) })

## A computed list (a filter). A write merges the visible items back by key;
## hidden items keep their places.
visible_lens : Lens(Model, List(Chore))
visible_lens = Lens.filtered(tasks_lens, |m, t| !(m.only_open and t.done), |t| t.id)

task_row : View(Chore)
task_row =
	Dvui.row(
		[Dvui.gap(8)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.text_of(|t| t.title),
			Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Parts")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# One component, mounted twice on two parts.
					Dvui.focus(left_lens, Stepper.ui),
					Dvui.focus(right_lens, Stepper.ui),
					Dvui.text_of(|m| "sum: ${(m.left.value + m.right.value).to_str()}"),
					Dvui.checkbox([Dvui.checked_of(|m| m.only_open), Dvui.on_toggle(|b, m| { ..m, only_open: b })], [Dvui.text("only open")]),
					# The filtered list: `Dvui.each` keeps every item write in place.
					Dvui.each(visible_lens, |t| t.id, task_row),
					Dvui.text_of(|m| "all: ${Str.join_with(m.tasks.map(|t| t.title), ", ")}"),
					# The stored list: plain each.
					Dvui.each(tasks_lens, |t| t.id, task_row),
				],
			),
		],
	)
```

- A component is a namespace (`Stepper :: [].{ ... }`) with its state type, its constructors, its actions and a view of its state. `Dvui.focus(lens, Stepper.ui)` mounts it. Do not name the view `view`, since that shadows the app's `view`. A bigger component goes in its own type module (`Counter.roc` next to the app, `import Counter`): `examples/dvui/pages_l3/` has one, mounted twice.
- Actions are plain named functions (`Counter.inc`), and so are an app's non-trivial handlers (`add`, `cap`): `expect Counter.inc(Counter.init("a")).count == 1` tests them with no view and no host. `Lens.lawful(lens, sample, f)` checks a hand-written lens in an `expect`.
- `Dvui.each` and `Dvui.focus` need `==` on the part (they skip parts that did not change). `Remote` has `==`. For a part with a function inside, use `Dvui.each_any` or `Dvui.focus_any`.
- **A list that the lens computes** (a filter): `Lens.filtered(items_lens, keep, key)` with plain `Dvui.each` (or its other name, `Dvui.each_computed`). Every item write, also from `on_click_run`, `on_*_with` or a task node in the row, stays in place, so the merge keeps the hidden items where they were.
- A tag-union part: `Dvui.focus_try(lens, view)` shows `view` on the `Ok` part; `Lens.case` makes the lens to one case, and `Dvui.switch_on` picks a page by a tag (`examples/dvui/pages_l3/`).
- **The parent decides:** `Dvui.focus_policy(lens, policy, view)` runs `policy` on the parent after every write from inside the child, to clamp, veto (reset a draft to its committed value) or route a request field. `Dvui.each_policy` is the list form ([CONCEPTS.md](CONCEPTS.md#parent-policies)).

## Shared state

State that many parts read (settings, the user) lives in the model's `shared` field. An item sees its own part (`local`) and the shared state (`shared`).

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.View
import core.Ctx
import core.Lens
import dvui.Dvui

## State that many parts read lives in the model's `shared` field.
Settings : { unit : Str, rate : I64 }

City : { name : Str, temp : I64, status : Str }

Model : { cities : List(City), shared : Settings }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	cities: [{ name: "Kyiv", temp: 4, status: "" }, { name: "Lisbon", temp: 17, status: "" }],
	shared: { unit: "C", rate: 1 },
}

## An item sees its own city (`local`) and the settings (`shared`).
Part : Lens.Shared(City, Settings)

shown : Part -> Str
shown = |p|
	if p.shared.unit == "F" {
		"${p.local.name}: ${(p.local.temp * 9 // 5 + 32).to_str()} F"
	} else {
		"${p.local.name}: ${p.local.temp.to_str()} C"
	}

## A task in the item: `io.focus(Lens.local({}))` writes the city alone.
refresh! : Io(Part) => Try({}, [Canceled])
refresh! = |io| {
	me = io.focus(Lens.local({}))
	me.write!(|c| { ..c, status: "refreshing" })
	io.sleep!(500)?
	me.write!(|c| { ..c, temp: c.temp + 1, status: "" })
	Ok({})
}

city : View(Part)
city =
	Dvui.row(
		[Dvui.gap(8)],
		[
			Dvui.text_of(shown),
			Dvui.text_of(|p| p.local.status),
			# An item handler may write the shared part too.
			Dvui.button([Dvui.on_click(|p| { ..p, shared: { ..p.shared, unit: if (p.shared.unit == "C") "F" else "C" } })], [Dvui.text("C/F")]),
			Dvui.button([Dvui.on_click_run(|p| p, refresh!)], [Dvui.text("Refresh")]),
		],
	)

cities_lens : Lens(Model, List(City))
cities_lens = Lens.new(|m| m.cities, |m, f| { ..m, cities: f(m.cities) })

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Shared")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# A change of `shared` refreshes every item, from any scope.
					Dvui.each_shared(cities_lens, |c| c.name, city),
					Dvui.text_of(|m| "unit: ${m.shared.unit}"),
				],
			),
		],
	)
```

- `Dvui.each_shared(lens, key, item)` gives each item a `Lens.Shared(Item, Shared)`. When `shared` changes, from any scope, every item refreshes.
- `Dvui.each_with(lens, key, shared_lens, item)` and `Dvui.focus_with` / `focus_shared` are the general forms.
- In an item task, `io.focus(Lens.local({}))` writes the item alone (`ticker.roc`'s `feed!`).
- More: [docs/BOINK_SHARED_STATE.md](../BOINK_SHARED_STATE.md) (composables, written for the web, and the same on the desktop).

## Files, other programs, the clipboard

The platform modules `pf.File`, `pf.Process`, `pf.Clipboard` and `pf.Desktop` take the task's `Io`, like `pf.WebSocket`. Every wait is a cancellation point, and what a call starts belongs to the task: canceling it ends a watch, kills a child process (SIGTERM, SIGKILL after 2 s), and leaves the old file when a write had not finished. Disk work runs on host threads, so a frame never waits for a slow disk.

These are excerpts of `examples/dvui/notes_l3/notes.roc` (the whole app type-checks and has a test script, `tests/dvui/sched/notes.scm`).

```roc
## Open: the system's chooser (the desktop portal); the follow! task of the new path reads it.
open! : Io(Model) => Try({}, NotesErr)
open! = |io| {
	picked = File.pick_open!(io, "Open a note", [{ label: "Text", extensions: ["txt", "md"] }]) ? |e| NotesFile(e)
	match picked {
		Picked(path) => io.write!(|m| { ..m, path, status: "opened" })
		Dismissed => io.write!(|m| { ..m, status: "nothing opened" })
	}
	Ok({})
}

## Autosave: `on_input_latest` cancels this task in its sleep at the next key (the debounce).
## The write is atomic: a temporary file, synced, then renamed over the old one.
autosave! : Str, Io(Model) => Try({}, NotesErr)
autosave! = |text, io| {
	io.sleep!(1_000)?
	path = io.read!(|m| m.path)
	if path != "" {
		File.write_text!(io, path, text) ? |e| NotesFile(e)
		io.write!(|m| { ..m, saved: text, status: "saved" })
	}
	Ok({})
}

## Follow the open file: read it, then reload it when another program changes it.
## `Dvui.effect(|m| m.path, ...)` runs it: a new path ends the old watch, no handle needed.
follow! : Str, Io(Model) => Try({}, NotesErr)
follow! = |path, io| {
	if path == "" {
		return Ok({})
	}
	first = File.read_text!(io, path) ? |e| NotesFile(e)
	io.write!(|m| { ..m, text: first, saved: first })
	result = File.watch!(
		io,
		path,
		|change, c|
			match change {
				Modified(_) | Created(_) => {
					text = File.read_text!(c, path) ? |e| NotesFile(e)
					# Our own save shows up here too: same text, nothing to do.
					c.write!(|m| if (text == m.saved) m else if (m.text == m.saved) { ..m, text, saved: text, status: "reloaded" } else { ..m, status: "changed on disk" })
					Ok({})
				}
				Removed(_) => {
					c.write!(|m| { ..m, status: "removed on disk" })
					Ok({})
				}
				Overflow => Ok({})
			},
	)
	match result {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(WatchErr(f)) => Err(NotesFile(f))
		Err(NotesFile(f)) => Err(NotesFile(f))
	}
}

## Another program: its output, a non-zero exit code is an `Output` too.
count! : Io(Model) => Try({}, NotesErr)
count! = |io| {
	text = io.read!(|m| m.text)
	out = Process.run!(io, { program: "wc", args: ["-w"], stdin: text.to_utf8() }) ? |e| NotesProcess(e)
	io.write!(|m| { ..m, words: "${Process.text(out).trim()} words" })
	Ok({})
}

copy! : Io(Model) => Try({}, NotesErr)
copy! = |io| {
	Clipboard.set_text!(io, io.read!(|m| m.text))
	io.write!(|m| { ..m, status: "copied" })
	Ok({})
}
```

- **Paths** are plain strings, relative to the working directory or absolute; `~` is not expanded (`Desktop.env!(io, "HOME")`). `File.data_dir!(io)` is the app's own directory (`$XDG_DATA_HOME/<app>`, created): settings and recent files go there.
- **Limits**: `File.read!` refuses more than 256 MiB (`TooLarge`; `read_max!` sets another limit); `Process.run!` kills a child whose output passes `max_output` (16 MiB by default).
- **A long-running program**: `Process.spawn!` gives a `Proc` that the task reads line by line (`read_line!`), writes to (`write!`, `close_stdin!`) and waits for (`wait!`). It belongs to the scope that spawned it: wrap it in a `Task.scope!` and the scope's end kills it. A child that writes much faster than the task reads is paused (1 MiB buffered), not buffered without end.
- **The desktop**: `Desktop.open!(io, url_or_path)` (`xdg-open`, macOS `open`, Windows `rundll32`), `Desktop.notify!(io, title, body)` (`notify-send`, macOS `osascript`, an error on Windows), `Desktop.env!(io, name)`.
- **Tests**: in the simulation, `file`, `process`, `chooser` and `clipboard` lines script all of it ([TESTING.md](TESTING.md#time-network-and-hosts)); nothing touches the machine.
- File drops onto the window are `Dvui.on_files` / `on_files_dropped` (paths); read them with `File.read!`.
- Files as handles, as a web file input gives them: `Dvui.file_button("Choose files…", [Dvui.on_picked(|got, m| ...)])` opens the system's chooser, and a drop on an `on_picked` node picks too; `got` is `Ctx.picked`'s record, and `Ctx.read_file!`, `digest_file!`, `save_copy!`, `file_url!` and `release_file!` take a file's `id` (at most 64 live). Local storage (`Ctx.load!` and the rest) is kept in `<data dir>/boink-storage.json`.

## Timers that do not drift, debounce, throttle

| You want | Use |
|---|---|
| A model write per tick (a clock face) | `Dvui.every(ms, \|t, m\| ...)` |
| Work per tick (polling, sampling) | `Timer.every!(io, ms, tick!)` in a task node |
| Wait until the input settles | `on_input_latest` with a sleep (above), or `Timer.debounce!(io, key, ms, task!)` |
| Measure time | `Timer.monotonic!(io)` (never jumps with the wall clock); `io.now!()` is the wall clock |

`while True { io.sleep!(1000)?; work }` drifts: each tick's work adds to the period. `Timer.every!` schedules tick n at start + n × ms on the monotonic clock, and a tick late by a whole period is skipped, not queued:

```roc
clock! : Io(Model) => Try({}, NotesErr)
clock! = |io|
	Timer.every!(
		io,
		1_000,
		|n, c| {
			c.write!(|m| { ..m, seconds: n })
			Ok({})
		},
	)
```

Throttle (at most one run per period, the first wins) is a few lines over the same clock:

```roc
## Run `task!` unless the last run started less than `ms` ago (the model keeps the time).
throttled! : Io(Model), U64, (Io(Model) => Try({}, NotesErr)) => Try({}, NotesErr)
throttled! = |io, ms, task!| {
	now = Timer.monotonic!(io)
	if now - io.read!(|m| m.last_run) < ms {
		return Ok({})
	}
	io.write!(|m| { ..m, last_run: now })
	task!(io)
}
```

## Errors the user sees

A task's error goes to standard error by default, and a desktop app started from a launcher has none to show. Two ways to put it in front of the user:

```roc
## A task node: `task_or` writes an error other than `Canceled` into the model.
Dvui.task_or("clock", clock!, |err, m| { ..m, status: "error: ${Str.inspect(err)}" }),

## A task a click starts: the same wrapper, by hand.
reported : (Io(Model) => Try({}, NotesErr)) -> (Io(Model) => Try({}, NotesErr))
reported = |task!| |io|
	match task!(io) {
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| on_err(e, m))
			Ok({})
		}
		Ok({}) => Ok({})
	}

Dvui.button([Dvui.on_click_run(|m| m, reported(open!))], [Dvui.text("Open")]),
```

Everything the host prints for the user (task failures, crashes) also goes to the app's log file, `~/.local/state/<app>/log`, and a fatal error writes a crash report next to it ([TROUBLESHOOTING.md](TROUBLESHOOTING.md#errors-and-crashes-in-tasks)). A task node inside an element with a `Dvui.id` is named by it in those lines (`[#search load roc]`), so give the panels of a screen ids.

## A library gets a narrower `Io`

`Io.restrict(io, allow)` gives an `Io` that can do only what `allow` says. Hand it to code that has no business with files or programs. A denied call fails at once without reaching the host (HTTP: `HttpErr(Network("denied: 1"))`; files and programs: their `FileIo`/`ProcessIo` error), and the tasks it starts inherit the restriction. Time, the model and starting tasks are always allowed. It is attenuation inside one program, not a sandbox: code that holds the full `Io` keeps it.

```roc
## A plugin that may only use the network.
net_only : Io.Allow
net_only = { net: Bool.True, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }

run_plugin! : Io(Model) => Try({}, [Canceled, PluginErr(Str)])
run_plugin! = |io| plugin_main!(Io.restrict(io, net_only))
```

## Testing a task

There are two levels. Pure `expect`s with `TestHost` check which tasks the model runs, and the render law. `roc test` runs them. A test script run by `--boink-test` runs the real tasks with virtual time and scripted HTTP.

```roc
app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.Remote
import core.View
import core.TestHost
import dvui.Dvui
import pf.Args

LoadErr : Http.Error

Model : { api : Str, query : Str, hits : Remote(Str, LoadErr) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle }

search! : Str, Io(Model) => Try(Str, LoadErr)
search! = |q, io| {
	io.sleep!(250)?
	api = io.read!(|m| m.api)
	Http.get("${api}/?q=${q}").send!(io, Http.as_text)
}

# The hits follow the query: a new query cancels the running search (a keyed task node,
# `effect`), so a stale answer never lands. (`View.load` keeps answers in a `Loaded` cache instead.)
hits_of! : Str, Io(Model) => Try({}, [Canceled])
hits_of! = |q, io| {
	io.write!(|m| { ..m, hits: Loading })
	match search!(q, io) {
		Ok(v) => io.write!(|m| { ..m, hits: Ready(v) })
		Err(Canceled) => {}
		Err(err) => io.write!(|m| { ..m, hits: Failed(err) })
	}
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Search")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|s, m| { ..m, query: s })]),
					Dvui.effect(|m| m.query, hits_of!),
					Dvui.label([], [Dvui.text_of(|m| Str.inspect(m.hits))]),
				],
			),
		],
	)

# Pure: which tasks the model runs, and the render law. `roc test` runs it.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("text_input#query", 0, "input", "ro")
	h2 = h1.fire_on("text_input#query", 0, "input", "roc")
	h1.tasks() == [" ro"] and h2.tasks() == [" roc"] and h2.lawful()
}
```

The script, `examples/dvui/lookup_l3/lookup.test.txt`:

```
args "http://a.test"
sim
route GET http://a.test/?q=roc 200 "roc-lang" 50
type #query "ro"
advance 100
type #query "roc"
advance 400
expect requests "GET http://a.test/?q=roc"
expect model "hits: Ready(\"roc-lang\")"
expect counters running=0
```

```sh
tools/zig/zig build dvui-test -Dapp=examples/dvui/lookup_l3/lookup.roc -Dscript=examples/dvui/lookup_l3/lookup.test.txt
zig-out/dvui/lookup --boink-test examples/dvui/lookup_l3/lookup.test.txt --boink-seeds 0..20
```

- `TestHost.tasks()` lists the mounted task nodes as `"name key"` (an `effect` has the name `""`). The test host runs no task.
- In the script, `sim` makes time virtual. `route` answers requests, `advance` moves the clock, and `expect requests` lists every request made so far. "ro" was canceled in its sleep, so it never asked.
- Without `-Ddvui` the test builds the headless host in seconds. All the verbs, seeds and the JSON report are in [TESTING.md](TESTING.md).
