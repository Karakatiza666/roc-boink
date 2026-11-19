# Round 1, concurrency design B: host first, fibers on the UI thread

Designer B. Angle: start from what a native Zig 0.17 host can do robustly, then derive the smallest Roc API
that a real app enjoys. JavaScript (promises, `Promise.all`/`race`, `AbortController`) is the floor.

All Roc in this document type-checks with `roc check` on nightly-2026-11-18 against a sketch platform
(`.tmp/gpuB/api/`, see 8). All numbers come from capped runs on this machine (section 7).

## 1. Summary

| Question | Answer |
|---|---|
| Where Roc runs | Only on the UI (main) thread. Roc refcounts are not atomic, and no Roc value crosses threads |
| How a task waits | Each task is a **stackful fiber** on the main thread (`std.Io.fiber.contextSwitch`, 3 registers). A hosted wait parks the fiber and returns to the loop |
| Who does I/O | A worker pool (`std.Io.Threaded`, blocking calls): HTTP(S), DNS, connect, TLS, socket reads and writes, stdin, stdout. Timers are on the main loop |
| How results come back | A worker pushes a completion onto a lock-free queue and wakes the UI loop (eventfd, `glfwPostEmptyEvent`, `SDL_PushEvent`, `dvui.refresh(window)`, Gooey's `Job.post`). The loop resumes the fiber on the main thread |
| How a task changes the UI | `io.write!(|m| ...)` applies the write to the model at once. The frame renders once, after the running fibers wait again |
| Roc API | `Io(s)`: `write!`, `sleep!`, `request!`, `get_text!`, `read_line!`, `print!`; fork/join `spawn!`/`Fut.await!`, `all!`, `race!`, `both!`, `timeout!`; keyed tasks `latest!` (latest wins) and `cancel!`; a view node `task(key, task!)` whose lifetime is its mount |
| Cancellation | Structured, not manual: a task ends with its view node or block, a keyed task ends when a newer one with its key starts, a child ends with its parent. A canceled task gets `Err(Canceled)` at its next wait. No `AbortController` to thread through |
| Websockets | The host gives roc-websocket a byte stream (TCP, plus TLS for `wss://`); the pure `Client` of roc-websocket does the protocol. One task owns the `Conn` and receives; any task or handler sends with a `Sender` (a plain value) |
| `std.Io.Evented` (io_uring) | Not usable: in Zig 0.17 its `netConnectIp`, `netLookup`, `netAccept` are `...Unavailable` (`lib/std/Io/Uring.zig:774-786`), and it schedules fibers on several threads with work stealing |
| Proven by experiment | Roc code runs on fibers: 1000 tasks with 300-level recursion and heap strings, 2 waits each, interleaved, all results right, 0 leaked allocations; 5 real HTTPS requests from 5 Roc fibers in parallel; a crash in one task leaves the others running |

## 2. Host architecture

### 2.1 Threads

| Thread | Owns | Runs |
|---|---|---|
| Main (UI) | Window, GPU, the Roc model, all Roc code, the task table, the timer heap, all fiber stacks | The event loop: input, handlers, timers, fiber resumes, render |
| Workers (`std.Io.Threaded`, `concurrent_limit` about 64, 1 MiB stacks) | One blocking operation each | DNS + connect + TLS handshake, one HTTP exchange, one socket read, the writes of one socket, one `std.http.Client` request |
| stdin reader (one worker) | stdin | Reads one line when a task asks for one |
| stdout/stderr writer (one worker) | A byte queue | Writes, so a blocked pipe never stalls the UI |

Why not threads for Roc: refcounts are not atomic. Why not a single-threaded event loop for the I/O:
`std.crypto.tls.Client` and `std.http.Client` are written against the blocking `Io.Reader`/`Io.Writer`
interface; `Io.Threaded` is the only complete `Io` in Zig 0.17 for networking (`Evented` = `Uring` on Linux
has no connect or DNS). A blocking call on a worker is the robust path today, and it lets the host reuse
`std.http.Client` (pool, keep-alive, chunked, redirects, TLS) unchanged.

### 2.2 The loop

```
loop {
    timeout = runnable fibers ? 0 : next timer - now           (-1 when none)
    backend.wait(timeout)          GLFW glfwWaitEventsTimeout / SDL_WaitEventTimeout / ppoll(display fd, eventfd)
    input events -> Roc handlers (main stack). A handler may start tasks: new fibers, runnable
    completions := atomic swap of the queue head (reverse it for FIFO) -> fibers runnable, with their results
    due timers -> fibers runnable
    resume runnable fibers, each until its next wait or its end, within a budget (8 ms), rest next turn
        (each io.write! has already changed the model and set dirty)
    if dirty: refresh holes (render law, as today) -> GPU frame
}
```

Wake from a worker: `push(completion); backend.wake()`. Per library (from their docs; the library is chosen in
parallel):

| Library | Wake from another thread |
|---|---|
| DVUI | `dvui.refresh(window, ...)` from a background thread calls `backend.refresh()` (SDL: pushes an event); the loop sleeps in `window.waitTime()` |
| Gooey | Its own model is this design: jobs on `io.concurrent` workers, `Job(Result).post(&result)` "copies a result and wakes the event loop", results drained on the next frame. No timer API (`cx.requestRenderAfter(ms)`) |
| Knots | GLFW on Linux: `glfwPostEmptyEvent()` is thread-safe |
| Raw Wayland/X11 | An `eventfd` in the `ppoll` set next to the display fd |

The host keeps one `Waker` interface (`wake()`, thread-safe) and one `wait(timeout)`, so the library adapter is
about 20 lines.

### 2.3 Fibers

| Part | Design | Evidence |
|---|---|---|
| Switch | `std.Io.fiber.contextSwitch` (rsp, rbp, rip on x86_64; sp, fp, pc on aarch64; all other registers are asm clobbers) through **one `noinline` function** | Inlined copies crashed: LLVM kept the `Switch` pointer in `rsi` across a switch (7.2). 26 ns per resume+yield pair |
| Entry | A naked trampoline (`leaq 8(%rsp),%rdi; jmp fiberMain`), as `Uring.zig:1404`. `fiberMain` calls the Roc thunk, marks the task done, switches to the loop | Works for Roc calls of 300 levels |
| Stack | `mmap` of 1 MiB with `MAP_NORESERVE` and a `PROT_NONE` guard page. Only touched pages cost memory | 10 000 tasks: same RSS with 256 KiB and 8 MiB reserves (7.2) |
| Stack pool | Up to 64 free stacks kept; `madvise(MADV_DONTNEED)` on release | A deep task does not pin its peak forever |
| Overflow | `SIGSEGV` on a `sigaltstack`: a fault address in a fiber guard page means "task stack overflow": report, abandon the fiber (as a crash) | The wasm host's `task_abort` does the same (doc 5.3) |
| Crash (`roc_crashed` in a task) | Report, mark the task failed, switch to the loop. Its Roc allocations leak; the app runs on | Tested: 1 of 1000 tasks crashes, 999 right |
| Budget | 72 KB to 77 KB of RSS per parked task of 300 levels (53 KB stack + its heap strings). 10 000 parked tasks: 700 MB | 7.2 |

Why fibers and not a continuation per wait: a task is direct-style code (`body = io.get_text!(url)?`), and a
wait can be deep in a call (inside roc-websocket's `receive!`, which calls `read_up_to!` several times per
frame). With callbacks, roc-websocket's `Client` could not be used at all.

### 2.4 Tasks in the host

```
Task { fiber, block (scope handle), key, parent, children, state: runnable | waiting(op) | done | canceled, result: erased thunk }
```

| Event | Host action |
|---|---|
| `start!(block, key, thunk)` | Key not "": cancel the live task of `block` with `key`. New task, runnable |
| `wait!(op)` | Timer: into the heap. I/O: `group.concurrent(worker)`. Park the fiber. Canceled task: return status 2 at once |
| `spawn!(thunk)` | New child task of the running task, runnable |
| `join!(id)` / `first!(ids)` | Park until done; give the status (3 done, 2 canceled, 0 crashed) or the index |
| `write!(block, f)` | Block live: call `f` on its model now (the scope lens, as a reply today), set dirty. Block gone: drop `f` |
| Cancel (key, `cancel!`, block freed, parent ended) | State canceled, all children too. Waiting on a timer: remove, resume with status 2. Waiting on a worker: `future.cancel(io)`; `Io.Threaded` interrupts the blocking syscall with `SIGIO` (`pthread_kill`, `Threaded.zig:1281`), the op ends with `error.Canceled`, resume with status 2 |
| A canceled task waits again | Status 2 at once. After 100 such waits, abandon the fiber (a leak, logged): a runaway task cannot keep a closed view alive |
| `freeBlock` (unmount, item removed, `show`/`switch` change) | Cancel the tasks of the block, as UNSUB does for subscriptions |
| Shutdown | Cancel all tasks, run the loop until they end (2 s grace), abandon the rest, `group.cancel(io)`, flush stdout, exit |

Results cross as **erased thunks** `Box(({} -> a))`: the host can drop any result it holds (a canceled
`Fut` nobody awaits) with the erased-callable drop that the wasm host already uses
(`abi.decrefErasedCallable`), without knowing `a`.

### 2.5 Operations

One hosted wait for all I/O, as `Await.wait!` today: `wait!(kind, num, a, b, bytes) => { status, num, text, body }`.

| Kind | Op | Where |
|---|---|---|
| 1 | HTTP request (`"METHOD url"`, headers as `name\tvalue` lines, body, timeout) | Worker: `std.http.Client.request` (pool, keep-alive, chunked, TLS); headers back as lines (the host splits nothing in Roc) |
| 2 | Sleep | Main-loop timer heap |
| 5 | Now | Main thread |
| 10 | Read a stdin line | stdin worker |
| 11 | Write stdout / stderr | Queue to the writer worker; no park |
| 20 | Connect a byte stream (host, port, `tcp`/`tls`) | Worker: `std.http.Client.connect(host, port, .tls)` gives a TLS `*Connection` with `reader()`/`writer()` (not released to the pool) |
| 21 | Write bytes to a stream | Worker; writes of one socket in order, one at a time |
| 22 | Read up to n bytes | Worker; one outstanding read per socket |
| 23 | Random bytes | Main thread (`io.randomSecure`) |

## 3. The Roc API

### 3.1 Shape

- A **task** is `Io(s) => Try({}, [Canceled, ..e])`. It does not get the model (as `Await` today, so the model
  stays unique). It writes with `io.write!(|m| ...)`, as often as it likes.
- Tasks start in three ways: a **view node** `Ui.task(key, task!)` (runs while mounted: websockets, stdin,
  initial loads), a **handler** `ctx.run!(task!)` / `ctx.latest!(key, task!)`, or a **task** (`io.latest!`,
  `io.spawn!`).
- **Errors**: `?` inside a task. An `Err` other than `Canceled` goes to stderr with `Str.inspect`. Show errors in
  the UI by writing them to the model.
- **Concurrency inside a task**: `all!`, `race!`, `both!`, `timeout!`, or `spawn!` + `Fut.await!`. Children end
  with their parent (structured concurrency, as `Io.Group` in Zig).
- **Cancellation by lifetime and by key**, no tokens: unmount cancels, a newer `latest!` with the same key cancels,
  `ctx.cancel!(key)` cancels. This replaces `AbortController` + `signal` + the stale-response check.

### 3.2 Types (as type-checked; the sketch platform, `.tmp/gpuB/api/platform/`)

```roc
## The capability of a running task. `s` is the model of the scope that started it.
Io(s) :: { block : U32, write! : (s -> s) => {} }.{
	Header : { name : Str, value : Str }
	Request : { method : Str, url : Str, headers : List(Io.Header), body : List(U8), timeout_ms : U64 }
	Response : { status : U16, headers : List(Io.Header), body : List(U8) }
	HttpErr : [HttpErr([Timeout, Network(Str)]), Canceled]

	new : U32, ((s -> s) => {}) -> Io(s)                      # the platform makes it
	zoom : Io(s), ((a -> a) -> (s -> s)) -> Io(a)            # the Io of a part

	write! : Io(s), (s -> s) => {}                            # change the model now; one frame later
	latest! : Io(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}   # sibling task, latest wins per key

	sleep! : Io(s), U64 => Try({}, [Canceled])
	now! : Io(s) => I64

	request! : Io(s), Io.Request => Try(Io.Response, Io.HttpErr)
	get_text! : Io(s), Str => Try(Str, [HttpErr([Timeout, Network(Str)]), Canceled, Status(U16), BadUtf8])

	spawn! : Io(s), (Io(s) => a) => Fut(a)
	all! : Io(s), List((Io(s) => a)) => Try(List(a), [Canceled])
	race! : Io(s), List((Io(s) => a)) => Try(a, [Canceled])           # losers are canceled
	both! : Io(s), (Io(s) => a), (Io(s) => b) => Try((a, b), [Canceled])
	timeout! : Io(s), U64, (Io(s) => a) => Try(a, [TimedOut, Canceled])

	read_line! : Io(s) => Try(Str, [Eof, Canceled])
	print! : Io(s), Str => {}
	eprint! : Io(s), Str => {}
}

Fut(a) :: { id : U64, take! : U64 => Box(({} -> a)) }.{
	await! : Fut(a) => Try(a, [Canceled])
	cancel! : Fut(a) => {}
}

## What a handler gets. Its tasks belong to the handler's scope (block).
Ctx(s) :: { block : U32, write! : (s -> s) => {} }.{
	run! : Ctx(s), (Io(s) => Try({}, [Canceled, ..e])) => {}
	latest! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	cancel! : Ctx(s), Str => {}
}

## A view node: the task runs while the node is mounted.
task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> Ui(s)
```

Hosted functions (`Host.roc`; a type variable only inside a `Box`):

```roc
wait! : U32, U64, Str, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }
write! : U32, Box((Box(m) -> Box(m))) => {}
spawn! : U32, Box(({} => Box(({} -> a)))) => U64
join! : U64 => U16
take! : U64 => Box(({} -> a))
first! : List(U64) => U64
cancel! : U64 => {}
cancel_key! : U32, Str => {}
start! : U32, Str, Box(({} => {})) => {}
```

`all!`, `race!`, `both!` and `timeout!` are 10 lines of Roc each over `spawn!`, `join!`, `take!`, `first!`
(`.tmp/gpuB/api/platform/Io.roc`). `timeout!` is `race!` of the task and a sleep, so a timed-out request is
canceled in flight.

### 3.3 Where the code lives

| Part | Place | Why |
|---|---|---|
| `spawn!`, `Fut`, `all!`, `race!`, `both!`, `timeout!` | A platform module (`pf.Io` or `pf.Task`) | They call generic hosted functions (`take! : U64 => Box(({} -> a))`). A record field cannot be generic, and a package cannot import the platform, so `packages/core` cannot type them |
| The monomorphic part of `Io(s)` (`write!`, `wait!`-based ops, `latest!`) and `Ctx` | `packages/core` (next to `Ctx`, replacing `Await`) | The frontend needs to name the task type for the `task` view node and the handlers, as it names `Ctx(s)` today |
| `task` view node | Core `View`: one more `Sub` kind, lifetime = mount, as `every` | The block platform keeps working: its host can implement it with JSPI later, or ignore it |

So on the GPU platform `io.all!(...)` is written `Task.all!(io, ...)` when `Io` lives in core (no static dispatch to a
platform function). The sketch puts everything in `pf.Io` for brevity.

### 3.4 Better than JavaScript

| JavaScript | Here |
|---|---|
| `AbortController`, pass `signal` to each `fetch`, check `aborted` | Lifetime and key: unmount, `latest!`, a parent's end. A canceled task fails at its next wait |
| Stale response check (`if (id !== latestId) return`) | Impossible: the stale task is canceled before its response can write |
| `Promise.race` leaves the losers running | `race!` cancels them (their requests too) |
| Unhandled rejections | A task's `Err` goes to stderr; `Canceled` is quiet |
| Shared mutable state from callbacks | Writes `s -> s` on the UI thread, in order; the model is never shared |
| `useEffect` cleanup for sockets | `Ui.task("chat socket", ...)`: the socket closes when the node goes |

## 4. Three apps

All three type-check against the sketch platform (`Ui` stands for the GPU frontend that the library evaluation
picks; only `Ui.task` and handlers with a `Ctx` matter here).

### 4.1 (a) Dashboard: 5 URLs in parallel, each as it arrives, then a total

```roc
app [Model, init, view] { pf: platform "./platform/main.roc" }

import pf.Ui
import pf.Io

Source : { url : Str, state : [Waiting, Loaded(U64, I64), Failed(Str)] }

Model : { sources : List(Source), total : Str }

urls : List(Str)
urls = [
	"https://example.com/",
	"https://httpbin.org/get",
	"https://api.github.com/zen",
	"https://www.google.com/",
	"https://httpbin.org/stream/5",
]

init : Model
init = { sources: urls.map(|url| { url, state: Waiting }), total: "loading..." }

set_state : Model, Str, [Waiting, Loaded(U64, I64), Failed(Str)] -> Model
set_state = |m, url, state| { ..m, sources: m.sources.map(|s| if s.url == url { ..s, state } else s) }

## One source: fetch, show it at once, give its size for the total.
fetch_one! : Io(Model), Str => Try(U64, [Canceled])
fetch_one! = |io, url| {
	started = io.now!()
	match io.timeout!(10_000, |c| c.get_text!(url)) {
		Ok(Ok(body)) => {
			size = body.count_utf8_bytes()
			ms = io.now!() - started
			io.write!(|m| set_state(m, url, Loaded(size, ms)))
			Ok(size)
		}
		Err(Canceled) | Ok(Err(Canceled)) => Err(Canceled)
		Err(TimedOut) => {
			io.write!(|m| set_state(m, url, Failed("timed out")))
			Ok(0)
		}
		Ok(Err(other)) => {
			io.write!(|m| set_state(m, url, Failed(Str.inspect(other))))
			Ok(0)
		}
	}
}

## All sources at once; the total when all are in.
load_all! : Io(Model) => Try({}, [Canceled])
load_all! = |io| {
	io.write!(|m| { ..init, sources: m.sources.map(|s| { ..s, state: Waiting }) })
	sizes = io.all!(urls.map(|url| |c| fetch_one!(c, url)))?
	total = sizes.fold(0.U64, |acc, r| acc + (r ?? 0))
	io.write!(|m| { ..m, total: "${total.to_str()} bytes from ${urls.len().to_str()} sources" })
	Ok({})
}

line : Source -> Str
line = |s|
	match s.state {
		Waiting => "${s.url}: ..."
		Loaded(size, ms) => "${s.url}: ${size.to_str()} bytes in ${ms.to_str()} ms"
		Failed(why) => "${s.url}: failed (${why})"
	}

view : Ui(Model)
view =
	Ui.col(
		[
			# Starts when mounted; "reload" restarts it (the running one is canceled).
			Ui.task("load", load_all!),
			Ui.button(
				"reload",
				|m, ctx| {
					ctx.latest!("load", load_all!)
					m
				},
			),
			Ui.lines(|m| m.sources.map(line)),
			Ui.text_of(|m| m.total),
		],
	)
```

### 4.2 (b) Chat: 2 permanent websockets, HTTP history, typing indicator

```roc
app [Model, init, view] { pf: platform "./platform/main.roc", ws: "./wslib/main.roc" }

import pf.Ui
import pf.Io
import pf.WsGpu
import pf.Ctx
import ws.Ws

Model : {
	messages : List(Str),
	draft : Str,
	typing : List(Str),
	status : Str,
	chat_out : [Offline, Online(WsGpu.Sender)],
	presence_out : [Offline, Online(WsGpu.Sender)],
}

init : Model
init = { messages: [], draft: "", typing: [], status: "connecting", chat_out: Offline, presence_out: Offline }

api : Str
api = "chat.example.com"

## Keep a socket open: connect, hand its sender to the model, deliver each
## message with `on_message`, reconnect with backoff when it drops. Ends only
## when canceled (its view node is removed, or the app quits).
keep_open! : Io(Model), Str, (Model, [Offline, Online(WsGpu.Sender)] -> Model), (Model, Str -> Model) => Try({}, [Canceled])
keep_open! = |io, url, set_out, on_message| {
	var $backoff = 500.U64
	while Bool.True {
		match WsGpu.connect!(io, { url: url }) {
			Ok(opened) => {
				$backoff = 500
				out = Online(WsGpu.sender(opened.conn))
				io.write!(|m| set_out(m, out))
				var $conn = opened.conn
				var $open = Bool.True
				while $open {
					match $conn.receive!() {
						Ok((next, Text(text))) => {
							$conn = next
							io.write!(|m| on_message(m, text))
						}
						Ok((next, Binary(_))) => {
							$conn = next
						}
						Err(Canceled) => return Err(Canceled)
						Err(_) => {
							$open = Bool.False
						}
					}
				}
				io.write!(|m| set_out(m, Offline))
			}
			Err(Canceled) => return Err(Canceled)
			Err(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = $backoff.times(2).min(30_000)
	}
	Ok({})
}

## A chat message from the server: "user\ttext".
add_message : Model, Str -> Model
add_message = |m, text| { ..m, messages: m.messages.append(text.replace_each("\t", ": ")) }

## A presence event: "typing\tuser". The name shows for 3 s after the last event.
on_presence! : Io(Model), Str => {}
on_presence! = |io, text|
	match text.split_first("\t") {
		Ok({ before: "typing", after: user }) => {
			io.write!(|m| if m.typing.contains(user) m else { ..m, typing: m.typing.append(user) })
			# A newer event for this user cancels the old timer (latest wins).
			io.latest!(
				"typing ${user}",
				|t| {
					t.sleep!(3_000)?
					t.write!(|m| { ..m, typing: m.typing.drop_if(|u| u == user) })
					Ok({})
				},
			)
		}
		_ => {}
	}

chat_socket! : Io(Model) => Try({}, [Canceled])
chat_socket! = |io| keep_open!(io, "wss://${api}/ws/chat", |m, out| { ..m, chat_out: out }, add_message)

## The presence socket, with roc-websocket's push driver `Ws.drive!`.
presence_socket! : Io(Model) => Try({}, [Canceled])
presence_socket! = |io| {
	var $backoff = 500.U64
	while Bool.True {
		match WsGpu.connect!(io, { url: "wss://${api}/ws/presence" }) {
			Ok(opened) => {
				$backoff = 500
				out = Online(WsGpu.sender(opened.conn))
				io.write!(|m| { ..m, presence_out: out })
				(_state, _ended) = Ws.drive!(
					{ send!: |c, msg| c.send!(msg), receive!: |c| c.receive!(), close!: |c, code, why| c.close!(code, why) },
					opened.conn,
					{},
					{
						on_open!: |st, c| Ok((st, c)),
						on_message!: |st, c, msg| {
							match msg {
								Text(text) => on_presence!(io, text)
								Binary(_) => {}
							}
							Ok((st, c))
						},
						on_close!: |st, _c, _closure| Ok(st),
					},
				)
				io.write!(|m| { ..m, presence_out: Offline })
			}
			Err(Canceled) => return Err(Canceled)
			Err(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = $backoff.times(2).min(30_000)
	}
	Ok({})
}

## The history, once, over HTTPS: one "user\ttext" per line.
history! : Io(Model) => Try({}, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
history! = |io| {
	body = io.get_text!("https://${api}/api/history?limit=50")?
	old = body.split_on("\n").drop_if(|l| l == "").map(|l| l.replace_each("\t", ": "))
	io.write!(|m| { ..m, messages: old.concat(m.messages), status: "ready" })
	Ok({})
}

send_draft! : Model, Ctx(Model) => Model
send_draft! = |m, ctx|
	match m.chat_out {
		Online(out) => {
			text = m.draft
			ctx.run!(|_io| WsGpu.send_text!(out, text))
			{ ..m, draft: "" }
		}
		Offline => { ..m, status: "offline: not sent" }
	}

## Tell the others we type, after 300 ms of quiet.
typed! : Model, Str, Ctx(Model) => Model
typed! = |m, text, ctx| {
	match m.presence_out {
		Online(out) =>
			ctx.latest!(
				"typing out",
				|io| {
					io.sleep!(300)?
					WsGpu.send_text!(out, "typing\tme")
				},
			)
		Offline => {}
	}
	{ ..m, draft: text }
}

typing_line : Model -> Str
typing_line = |m|
	match m.typing {
		[] => ""
		[one] => "${one} is typing..."
		many => "${Str.join_with(many, ", ")} are typing..."
	}

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("history", history!),
			Ui.task("chat socket", chat_socket!),
			Ui.task("presence socket", presence_socket!),
			Ui.text_of(|m| m.status),
			Ui.lines(|m| m.messages),
			Ui.text_of(typing_line),
			Ui.row([Ui.input(|m| m.draft, typed!), Ui.button("send", send_draft!)]),
		],
	)
```

Notes: the two sockets, the history load, each typing timer and each send are separate fibers. A `Sender` in
the model is a plain value (`{ sock : U64 }`), so a handler can send while the socket task waits in `receive!`.
Leaving the chat screen (the `task` nodes unmount) cancels both socket tasks: `receive!` gives
`Err(Canceled)`, the task returns, the host closes the sockets.

### 4.3 (c) Debounced search, the stale request canceled

```roc
app [Model, init, view] { pf: platform "./platform/main.roc" }

import pf.Ui
import pf.Io
import pf.Ctx

Model : { query : Str, results : List(Str), status : Str }

init : Model
init = { query: "", results: [], status: "" }

search! : Io(Model), Str => Try({}, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
search! = |io, query| {
	io.sleep!(250)? # the debounce: a newer keystroke cancels the task here
	io.write!(|m| { ..m, status: "searching ${query}..." })
	body = io.get_text!("https://api.example.com/search?q=${percent(query)}")? # canceled in flight too
	found = body.split_on("\n").drop_if(|l| l == "")
	io.write!(|m| { ..m, results: found, status: "${found.len().to_str()} results" })
	Ok({})
}

typed! : Model, Str, Ctx(Model) => Model
typed! = |m, text, ctx|
	if text == "" {
		ctx.cancel!("search")
		{ ..m, query: text, results: [], status: "" }
	} else {
		ctx.latest!("search", |io| search!(io, text))
		{ ..m, query: text }
	}

## Percent-encode a query value (RFC 3986 unreserved bytes stay).
percent : Str -> Str
percent = |text| {
	hex = "0123456789ABCDEF".to_utf8()
	digit = |n| hex.get(n.to_u64()) ?? '0'
	bytes = text.to_utf8().fold(
		[],
		|acc, b|
			if (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '-' or b == '_' or b == '.' or b == '~' {
				acc.append(b)
			} else {
				acc.append('%').append(digit(b // 16)).append(digit(b % 16))
			},
	)
	Str.from_utf8_lossy(bytes)
}

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.input(|m| m.query, typed!),
			Ui.button(
				"stop",
				|m, ctx| {
					ctx.cancel!("search")
					{ ..m, status: "stopped" }
				},
			),
			Ui.text_of(|m| m.status),
			Ui.lines(|m| m.results),
		],
	)
```

Debounce and cancellation are one mechanism: the sleep at the start of the task is the debounce window; the
key makes the newest keystroke win; the in-flight request of a stale task is interrupted on its worker
(`SIGIO`), so it cannot write.

### 4.4 stdio (also type-checked, `.tmp/gpuB/api/stdio.roc`)

```roc
stdin! : Io(Model) => Try({}, [Canceled])
stdin! = |io| {
	var $more = Bool.True
	while $more {
		match io.read_line!() {
			Ok(line) => {
				io.print!(line.with_ascii_uppercased())
				io.write!(|m| { ..m, lines: m.lines.append(line) })
			}
			Err(Eof) => {
				io.write!(|m| { ..m, eof: Bool.True })
				$more = Bool.False
			}
			Err(Canceled) => return Err(Canceled)
		}
	}
	Ok({})
}
# view: Ui.col([Ui.task("stdin", stdin!), Ui.lines(|m| m.lines)])
```

## 5. Fallback without fibers: callbacks

If fibers prove unsafe (a platform without the asm, a debugger or sanitizer that cannot follow them), the
same host serves the existing `Ctx` style: each wait is an effect with a reply `X -> (s -> s)` (`Ctx.get!`,
`Ctx.after!`, `Ctx.debounce!` exist today). The worker pool, the completion queue and the wake do not change;
only "resume a fiber" becomes "call the boxed reply".

A sketch, not type-checked (`from_response` and `total_of` are left out):

```roc
# (a) in callback style: no all!, so the app counts in the model.
reload : Model, Ctx(Model) => Model
reload = |m, ctx| {
	for url in urls {
		ctx.get!(url, |r| |s| {
			done = set_state(s, url, from_response(r))
			if done.sources.all(|x| x.state != Waiting) { ..done, total: total_of(done) } else done
		})
	}
	{ ..m, sources: m.sources.map(|x| { ..x, state: Waiting }) }
}
```

What is lost: roc-websocket's `Client` (it needs a blocking `read_up_to!`); the host would implement whole-message
`Ws.Core` in Zig (handshake, framing, masking, ping, close: about 500 lines, as the Workers adapter has from its
runtime), with a subscription node `ws(url, on_message)` and `ctx.ws_send!(key, text)`. No `all!`/`race!`
(the app keeps counters in the model), no timeout of a sequence, no cancel of a running request (only a
dropped reply). Search keeps working with `debounce!` plus a request id in the model to drop stale replies.

## 6. roc-websocket on this platform

Choice: **the host gives a byte stream, roc-websocket's pure `Client` does the protocol** (adapter
`WsGpu`, type-checked in `.tmp/gpuB/api/platform/WsGpu.roc`).

| Option | For | Against |
|---|---|---|
| Byte stream + Roc `Client` (chosen) | Reuses the tested package (133 expects, 28 + 64 checks); same semantics as the basic-cli adapter; `wss://` for free from `std.http.Client.connect(.tls)`; fibers make `read_up_to!` natural | One fiber wake per read chunk (cheap: 26 ns switch + about 10 us wake); a ping is answered when the task reads (it always waits in `receive!`, so promptly) |
| Whole-message `Ws.Core` in Zig | One wake per message; ping/pong without Roc | Zig std 0.17 has no WebSocket client (`lib/std/http/` has none); about 500 lines to write and test; a second implementation to keep in step |

Plan:

1. roc-websocket 0.0.8: 0.0.7 does not compile on nightly-2026-11-18. `Ws.messages` passes `Err(Unknown)` to
   `Stream.custom`, whose size is now `[Known(U64), Unknown]` (`src/Ws.roc:215`). The fix is `Unknown`
   (checked in a copy, `.tmp/gpuB/api/wslib/Ws.roc`).
2. Host: kind 20 `connect` (worker: `client.connect(host, port, .plain|.tls)`, `closing = true` so the pool never
   reuses it; the socket gets an id), kind 22 `read` (worker: `connection.reader().readSliceShort` up to n), kind 21
   `write` (worker, in order per socket), kind 23 random. On cancel of a parked read: interrupt the worker. On task end
   or block free: close the socket.
3. `WsGpu` (in the platform): `connect! : Io(s), Ws.ConnectRequest => Try(Ws.Opened(WsGpu.Conn), WsGpu.Error)`,
   `Conn = Client.Conn(WsGpu.Link, WsGpu.Errors)`, `Errors = [Net(Str), Canceled]`, `sender : Conn -> Sender`,
   `send_text! : Sender, Str => Try({}, [Net(Str), Canceled, Closing])` (pure `Frame.encode` with a random mask,
   then a raw write), `ops` with `Ws.Core`, `Ws.Ping`, `Ws.Pong`, `Ws.Frames`, `Ws.Poll`, and `ReceiveWithin`
   via `io.timeout!`.
4. Tests: the roc-basic-cli-websocket Python echo/ping servers (`tests/echo_server.py`, `ping_server.py`) against
   a headless build of the platform: 3 connections at once, a ping while the task waits, a close from either
   side, cancel during `receive!`, `wss://` against a local TLS server.

## 7. Experiments (all capped with `systemd-run ... MemoryMax`, sources in `.tmp/gpuB/`)

### 7.1 HTTPS with `std.http.Client` (`https.zig`, `ka.zig`, `ca.zig`; ReleaseSafe, `Io.Threaded`)

| Measure | Result |
|---|---|
| Real servers | example.com 200 (577 B), www.google.com 200 (87 KB), httpbin.org/get 200, httpbin.org/stream/20 200 (chunked, 3930 B), api.github.com/zen 200 |
| CA bundle | `Bundle.rescan` from `/etc/ssl/certs/ca-certificates.crt`: 0.75 ms, 120 certificates, 128 KB. `std.http.Client` does it at the first HTTPS request |
| 5 URLs one after another | 923 ms |
| 5 URLs at once (`Io.Group.concurrent`, one thread each) | 352 ms |
| Keep-alive | httpbin.org three times on one client: 1003 ms, 203 ms, 134 ms (the TLS connection is reused). example.com varied 120 ms to 1216 ms between runs (network) |
| Memory | Peak RSS of the whole test 9.2 MB; binary 8.7 MB (ReleaseSafe, with TLS) |

### 7.2 Roc tasks on fibers (`fib/`: a native test platform, Zig host, `roc build --target x64musl`)

The host runs each Roc task (`task! : U64 => U64`) on its own fiber. Task n recurses 200 + n % 100 levels with a
heap string in each frame, waits twice at the bottom (hosted `roc_wait`), then uses every frame again; the
result is checked. Waits go to `Io.Threaded` workers (pool mode) or a main-loop timer list (timer mode); a
worker pushes the completion onto a lock-free stack and writes an eventfd; the loop `poll`s and resumes.

| Run | Wall | Result | Stack at the wait (max) | RSS per parked task | Wake to resume |
|---|---|---|---|---|---|
| 10 tasks, pool | 44 ms | all right, 0 live Roc allocations | 37 KB | 82 KB | avg 6 us, max 18 us |
| 100 tasks, timer, stacks pre-filled | 55 ms | all right | 53 KB (touched: 53 KB) | (pre-filled) | poll ms rounding |
| 1000 tasks, pool | 88 ms | all right | 53 KB | 77 KB | avg 4.3 ms (backlog of 3000 resumes) |
| 1000 tasks, 64 KiB stacks | 98 ms | all right | 53 KB of 64 | 96 KB | |
| 10 000 tasks, timer, 256 KiB stacks | 496 ms | all right | 53 KB | 72 KB (700 MB total) | queueing |
| 10 000 tasks, timer, 8 MiB stacks | 491 ms | all right | 53 KB | 72 KB (same: lazy commit) | |
| 1000 tasks, task 777 calls `crash` | 90 ms | 999 right, 1 crashed and abandoned | | | |
| 5 HTTPS fetches + 15 sleeping tasks, all Roc fibers | 457 ms | all 5 status 200 (577 B, 240 B, 15 B, 87 KB, 975 B) | | | avg 12 us |
| Context switch alone | | 26 ns per resume+yield pair (1 000 000 pairs) | | | |

Findings:

- Roc native code runs unchanged on a fiber stack: no thread-locals, no stack walking; refcounts stay right with
  interleaved tasks (0 live allocations after each run).
- About 177 bytes of stack per Roc frame of this recursion at `--opt speed`. A 1 MiB reserve gives about
  5000 levels; reserve costs only address space.
- **Codegen hazard**: with `std.Io.fiber.contextSwitch` inlined at several call sites in one function,
  LLVM kept the `Switch` pointer in `rsi` from an earlier iteration (the asm writes `rsi` when the other side
  resumes us), and the second resume read garbage (`SIGSEGV`, `rsi = 0xfaf0`). Fixed by one `noinline`
  `switchCtx(old, new)`; Uring wraps it the same way and always uses the returned message.
- Link: the musl `libc.a` of the Roc test platforms lacks `statx`, which `Io.Threaded` uses for file stat, so
  the CA bundle load failed (`CertificateBundleLoadFailure`) until the host exported a `statx` that calls the
  syscall. The Zig-built musl `libc.a` lacks `getpid` and friends (Zig 0.17 implements them in Zig), and is not
  PIC by default. The platform must ship a matching libc or target `x64glibc`.
- `std.Io.Threaded` `concurrent` spawns a thread per concurrent blocking op up to `concurrent_limit` (1000
  sleeping waits = up to 1000 threads in pool mode). Timers must stay on the main loop; the limit must be set.

### 7.3 Zig 0.17 `std.Io` survey (`tools/zig/lib/std/Io*.zig`)

| Implementation | State |
|---|---|
| `Io.Threaded` (19 966 lines) | Complete: files, net (connect, DNS, accept), processes, `async`/`concurrent`/`Group`/`Select`/`Queue`, cancel by `SIGIO`. Default thread stack 16 MiB (set `stack_size`) |
| `Io.Evented` = `Uring` on Linux (6110 lines) | Fibers (60 MiB reserved each, `min_stack_size`, `Uring.zig:256`) on a pool of threads with work stealing (`steal_ready_search`); `thread_limit = 0` keeps one thread. Net connect, listen, accept, DNS, unix sockets are `...Unavailable` (`Uring.zig:774-786`). Not usable for HTTP; fibers that move between threads are wrong for Roc anyway |
| `Kqueue`, `Dispatch` | BSD, macOS. Not needed for Linux first |
| `Io.fiber` | Public: `Context` and `contextSwitch` for x86_64, aarch64, riscv64. What this design uses |

## 8. Type-check artifacts

`.tmp/gpuB/api/`: `platform/{main,Host,Io,Fut,Ctx,Ui,WsGpu}.roc`, apps `dashboard.roc`, `chat.roc`,
`search.roc`, `stdio.roc`, `check.roc`; all pass `roc check` (nightly-2026-11-18). They are a sketch: the
platform has no host, and the generic hosted functions (`spawn!`, `take!`) are type-checked, not built.

## 9. Risks

| Risk | Mitigation |
|---|---|
| Fiber switch codegen (met once, 7.2) | One `noinline` switch; a host test that resumes from several call sites in one function; build the host in ReleaseSafe and Debug in CI |
| Stack overflow in a task kills the app | Guard page + `sigaltstack` handler: abandon the task (as a crash). Not yet built |
| Debuggers, profilers, sanitizers do not follow fibers | gdb shows the fiber's own frames (seen in 7.2), not the loop below. A host flag runs each task to completion on the main stack for debugging (no concurrency) |
| Windows: a fiber must update the TIB stack bounds | Use `CreateFiber`/`SwitchToFiber` on Windows; the API does not change |
| One `tls.Client` read on one worker while another worker writes | Not verified that `std.crypto.tls.Client` allows that (a TLS 1.3 `KeyUpdate` read may need a write). Test it; else a per-socket mutex, or one worker per socket that alternates with `poll` |
| Thread count grows with blocking ops | `concurrent_limit` about 64; above it, the host queues ops. Websockets: one blocked read each, fine for "several" |
| A task that never waits freezes the UI | As in JS. An `io.yield!()` (resume next frame), and a host warning when one resume takes over 50 ms |
| Cooperative cancel can be ignored | Waits after a cancel give `Canceled` at once; after 100, the host abandons the fiber (its allocations leak) |
| Generic hosted functions (`take! : U64 => Box(({} -> a))`) | Type-checked only. Build a 50-line native test platform first (as 7.2) to check the erased-thunk ABI and its drop |
| The generic part cannot live in `packages/core` | `pf.Task` with `Task.all!(io, ...)`; core keeps the monomorphic `Io(s)`, `Ctx` and the `task` node (3.3) |
| roc-websocket 0.0.7 fails on nightly-2026-11-18 | Release 0.0.8 (one line, 6) |
| Model captured by a task closure | Same promise as replies today (doc 6.7); port `dbgCapture` to the native check host |
| `std.Io` API churn between Zig releases | Pin Zig (already in `tools/zig`); keep all `std.Io` use in one host file |

## Sources

- Zig 0.17 std: `lib/std/Io.zig`, `lib/std/Io/Uring.zig`, `lib/std/Io/Threaded.zig`, `lib/std/Io/fiber.zig`,
  `lib/std/http/Client.zig`, `lib/std/crypto/Certificate/Bundle.zig` (in `tools/zig/lib/std`).
- [Gooey](https://github.com/duanebester/gooey): jobs on `io.concurrent`, `Job.post` wakes the loop, no timer API.
- [DVUI README](https://raw.githubusercontent.com/david-vanderson/dvui/main/README.md) and forks
  ([dasimmet/dvui](https://github.com/dasimmet/dvui)): `dvui.refresh(window, ...)` from a background thread, `waitTime()`.
- [Knots on Ziggit](https://ziggit.dev/t/knots-a-library-for-building-guis-with-zig/15244): GLFW on Linux.
