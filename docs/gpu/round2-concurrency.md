# Round 2: concurrency for the GPU desktop platform (one design)

Status: design, 2026-11-19. Inputs: `round1-concurrency-A.md` (functional angle), `round1-concurrency-B.md`
(host first, with a native fiber experiment), `round1-architecture.md` (platform/core seam),
`round1-libraries.md` (DVUI: immediate mode, host-owned retained tree, wake by `dvui.refresh`).

Every Roc signature and all four apps in this document were type-checked with the project compiler
(`tools/roc/roc`, nightly-2026-11-18-a520eed) against stub packages in `.tmp/conc2/` (section 12). The
scripted `Io` was also built and run. Every command ran under `systemd-run ... MemoryMax=16G`.

## 0. The design in one paragraph

A **task** is a direct-style function `Io(s) => Try({}, [Canceled, ..e])`. It runs on its own stackful
fiber on the UI thread and waits in place. It never holds the model. It changes the model with
`io.write!(f)`, which is applied at once and shown in the next frame, and it reads the model with
`io.read!(f)`. Each task has an owner: a **view node** (`task`, `task_of`, `load`; the task runs while
the node is mounted, and `task_of` restarts it when its key changes), the **block of a handler**
(`ctx.run!`, `ctx.latest!`), or a **scope of a parent task** (`io.run!`, `io.latest!`,
`Task.spawn!`). When the owner goes, the task is canceled: its next wait gives `Err(Canceled)`, `?`
unwinds it, and from then on its writes are dropped, so a stale task can never change the model.
Concurrency inside a task is `Task.spawn!` plus `fut.await!()` (start now, await later), bounded by
scopes (every task body is one; `Task.scope!` opens a narrower one), plus `Task.all!`, `Task.race!`
and `Task.timeout!`. The core holds everything that is monomorphic (`Io`, the view nodes, `Remote`);
the generic combinators are in the platform module `Task`, because only a platform can declare the
generic hosted functions they need. WebSockets implement roc-websocket's feature records on
**host-owned connections**: Zig does TCP, TLS, framing, Pong and the closing handshake on worker
threads, a connection is a plain handle that any handler can `send!` on without waiting, and
`receive!` is a cancel-safe wait. All blocking I/O runs on a `std.Io.Threaded` worker pool; a
completion queue plus `dvui.refresh` wakes the loop.

## 1. Decisions

| # | Question | A | B | Chosen | Why |
|---|---|---|---|---|---|
| 1 | Name of the capability | `Io(s)`, 5 fields | `Io(s)`, 2 fields, all in the platform | `Io(s)` in **core**, 4 monomorphic fields (`call!`, `write!`, `model!`, `start!`) | The view nodes must name the task type, so `Io` is in core. 4 fields: every wait goes through `call!`; `start!` serves `run!`/`latest!`; `model!` serves `read!` |
| 2 | How a task changes the model | `commit!`, applied at once | `write!`, applied at once | **`write!`, applied at once**, frames coalesce per loop turn | "A write" is already the docs' word for `s -> s`. Applied at once gives read-your-writes for `read!` and keeps the host simple; batching would only move the same work |
| 3 | Can a task read the model | `peek!(f)` | no | **`read!(f)`** | Long-lived loops (an outbox pump, a poll whose interval is in the model) need the current value without a restart. `f` keeps the model unshared |
| 4 | What a task returns | `Try({}, e)`, any `e` | `Try({}, [Canceled, ..e])` | **`Try({}, [Canceled, ..e])`** | Lets the wrapper tell the quiet `Canceled` from a real error with a pattern match; `?` on any wait adds `Canceled` anyway |
| 5 | Writes after cancel | dropped | applied until the next wait | **dropped** | Makes "a stale response never lands" a guarantee, with no request ids |
| 6 | Futures | none exposed; `all!`/`both!`/`race!`/`timeout!` | `spawn!` + `Fut.await!` + the four | **`Task.spawn!` + `fut.await!`, bounded by scopes**; `all!`, `race!`, `timeout!`; `Task.scope!` | Start-now-await-later is the most convenient primitive (heterogeneous pairs, "start the history, connect, then await it"). It does not leak: a child belongs to the current scope of its task and is canceled when the scope ends. `both!` is dropped (two `spawn!`s) |
| 7 | Keyed starts | `spawn!(key)` in handler and task | `latest!` (key), `run!` | **`run!`, `latest!`, `cancel!` with the same meaning on `Ctx` and on `Io`** | One vocabulary in handlers and tasks. "Latest wins" is the debounce, the autosave and the typing timer |
| 8 | View node | `live(key_fn, task)` | `task(name, task)` | **`task(name, t)` and `task_of(key_fn, t)`**, as `text`/`text_of` | Static for sockets and stdin; keyed for loads that follow the model (search, reload rounds) |
| 9 | `resource`/`Remote` | in core | none | **`Remote(a, e)` and `load` in core** (pure Roc over `task_of`; frontends re-export) | 20 lines, no host cost, removes the most common boilerplate (search, detail panes). `Failed(e)` keeps the error typed (A had `Str`) |
| 10 | WebSocket layering | host owns the wire, whole messages | byte stream, roc-websocket `Client` in Roc | **host owns the wire** (A), byte streams later as an addition | Section 7.1: pings answered while the app is busy, framing off the UI thread, cancel-safe `receive!`/`receive_within!` (B's design loses bytes when a `receive!` is canceled mid-frame), `send!` from any handler, and the same semantics as the browser's WebSocket, so the web platform can offer the same module |
| 11 | roc-websocket 0.0.7 fix in `Ws.roc:215` | not needed (A used it unmodified) | needed: `Err(Unknown)` to `Unknown` | **No fix. B's fix breaks it** | Section 2: B's error came from the `roc-syntax` MCP checker, which runs nightly-2026-10-14. On the project's nightly-2026-11-18 the original compiles and B's change is a type error |
| 12 | Stack | 16 MiB reserve, 256 KiB guard | 1 MiB, one guard page | **8 MiB reserve (as the main thread), 256 KiB guard**, lazily committed, pooled | Same recursion limit in a handler and in a task. Reserve costs only address space (B measured equal RSS at 256 KiB and 8 MiB). Large guard because stack probes are not verified |
| 13 | Overflow and `crash` | abandon the fiber; allocator canary | abandon the fiber | **Abandon the task tree up to its root task, log the path; fatal only when the fault is inside the host allocator** | A crash is a bug: it propagates up like an exception in a nursery, so a parent cannot loop on a child that crashes. The app keeps running |
| 14 | Fairness | cooperative, `sleep!(0)` | cooperative, `yield!` | **cooperative; 8 ms budget per loop turn; `io.yield!()`** | `yield!` returns at once while the turn has budget left, otherwise after the frame |
| 15 | Where blocking I/O runs | `std.Io` Evented (Uring) I/O thread | `std.Io.Threaded` pool | **`std.Io.Threaded` pool** (B) | Uring in Zig 0.17 has no connect or DNS (`Uring.zig:774-786`); `std.http.Client` and TLS run unchanged on Threaded |
| 16 | Fiber switch | `contextSwitch` | `contextSwitch` through one `noinline` function | **one `noinline` switch** (B) | B saw LLVM keep a pointer in `rsi` across an inlined switch |
| 17 | stdio | `read_line!`, `print!` | `read_line!`, `print!`, `eprint!` | **`read_line!`, `print!`, `eprint!` on `Io`**; `ctx.log!` in handlers | A line API covers interactive and piped use; prints are queued and never wait |
| 18 | Tests | `Io.scripted`, TestHost task keys, simulation host | native experiments | **all of A's, plus seeded orderings of same-time completions** in the simulation host | Section 9 |
| 19 | Web portability | yes (JSPI) | not discussed | **kept**: core `Io` fields map onto JSPI waits; the web platform exposes the same `Task` and `WebSocket` modules | Section 10 |

## 2. Corrections to round 1

| Claim | Finding (verified) |
|---|---|
| B: "roc-websocket 0.0.7 does not compile on nightly-2026-11-18; fix `Err(Unknown)` to `Unknown` at `src/Ws.roc:215`" | **Wrong for the project compiler.** `tools/roc/roc version` is nightly-2026-11-18-a520eed. With it, a copy of 0.0.7's `Ws.roc` plus a use of `Ws.messages` checks with no errors, and B's change gives `type mismatch ... Unknown ... But the function needs the second argument to be: Try(U64, [Unknown])`. In this nightly `Stream.custom : state, Try(U64, [Unknown]), ...`. The error B saw comes from the `roc-syntax` MCP `roc_check`, which runs nightly-2026-10-14-38a3029 (recorded in `~/.local/share/roc-syntax-mcp/roc/use`); there the size is `[Known(U64), Unknown]`. roc-websocket 0.0.7 targets nightly-2026-11-15 (its `.roc-version`) and is right. **No 0.0.8 is needed for this.** Its 26 tests pass on the project compiler |
| B: the sketch in `.tmp/gpuB/api/` passes `roc check` | It fails with the project compiler, only because of the patched `wslib/Ws.roc` copy (1 error in every app) |
| Tooling | For this repository, check Roc with `tools/roc/roc check` (or start the MCP server with `ROC=tools/roc/roc`). The MCP `roc_check` on this document's apps reports only the same roc-websocket line, the old compiler's view of it |

## 3. The Roc API

### 3.1 Core: `Io(s)` (new `packages/core/Io.roc`)

```roc
## The capability of a running task: a direct-style fiber that waits in place.
##
## A task is `Io(s) => Try({}, [Canceled, ..e])`. It never holds the model:
## it changes it with `write!` (applied at once, shown in the next frame) and
## reads it with `read!`. Every wait is a cancellation point: once the task's
## owner (a view node, a key, a parent task or scope) cancels it, the wait
## gives `Err(Canceled)` and `?` unwinds the task. After that, `write!` and
## the starts are dropped, so a stale task can never change the model.
##
## The four fields are what a platform implements. They are monomorphic on
## purpose: a record field cannot be generic, so the generic combinators
## (`spawn!`, `all!`, `race!`, `timeout!`, `scope!`) are in the platform's
## `Task` module.
Io(s) :: {
	call! : U32, U64, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) },
	write! : (s -> s) => {},
	model! : {} => s,
	start! : Str, (Io(s) => {}) => {},
}.{
	Header : { name : Str, value : Str }

	## Left out: `method` GET, no `headers`, no `body`, `timeout_ms` 30 s (0: none).
	Request : { url : Str, method ?: Str, headers ?: List(Io.Header), body ?: List(U8), timeout_ms ?: U64 }

	## A 4xx or 5xx is a response too.
	Response : { status : U16, headers : List(Io.Header), body : List(U8) }

	HttpErr : [HttpErr([Timeout, Network(Str)]), Canceled]

	## For platforms: the `Io` of a scope, from its four primitives.
	new : { call! : ..., write! : ..., model! : ..., start! : ... } -> Io(s)

	## Change the model now. The next frame shows it. Dropped when this task
	## was canceled.
	write! : Io(s), (s -> s) => {}

	## Read the model now through `f`. Keep what `f` gives, not the model.
	read! : Io(s), (s -> a) => a

	## The `Io` of a part: writes and reads go through `lens`.
	focus : Io(s), Lens(s, a) -> Io(a)

	## Wait `ms` milliseconds.
	sleep! : Io(s), U64 => Try({}, [Canceled])

	## Let the frame render and the other tasks run, then go on. Returns at
	## once while this loop turn has budget left.
	yield! : Io(s) => Try({}, [Canceled])

	## Milliseconds since the Unix epoch (virtual in the simulation host).
	now! : Io(s) => I64

	## Send a request and wait for the response.
	request! : Io(s), Io.Request => Try(Io.Response, Io.HttpErr)

	## GET `url`, the body as text. A status other than 2xx is `Status(code)`.
	get_text! : Io(s), Str => Try(Str, [HttpErr([Timeout, Network(Str)]), Canceled, Status(U16), BadUtf8])

	## The next line of standard input, without its line end.
	read_line! : Io(s) => Try(Str, [Eof, Canceled])

	## Write `text` and a line end to standard output. Queued: it never
	## waits, and lines keep their order.
	print! : Io(s), Str => {}

	## The same, to standard error.
	eprint! : Io(s), Str => {}

	## Start `task!` beside this one, in the current scope of this task: it
	## ends at the latest when that scope ends. Fire and forget.
	run! : Io(s), (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Start `task!` under `key` in the current scope. A task of this scope
	## with the same key is canceled first: the latest wins.
	latest! : Io(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Cancel the task of the current scope with this key, if it runs.
	cancel! : Io(s), Str => {}

	## For tests, with no host: HTTP answers from `script` (first entry with
	## the method and URL; status 0 when none), sleeps and yields return at
	## once, `read!` sees `model`, writes are dropped, started tasks do not
	## run, `Task` combinators run their children in order.
	scripted : s, List({ method : Str, url : Str, status : U16, body : Str }) -> Io(s)

	## For platforms: True when this `Io` is `scripted`.
	is_scripted! : Io(s) => Bool
}
```

`call!` kinds (status 2 means canceled for every kind that waits): 0 mode, 1 HTTP, 2 sleep, 3 yield, 5 now,
10 read a line, 11 print (no wait), 12 cancel a key (no wait). New kinds are platform additions with no core
change, which replaces the architecture round's proposal C2 (`Effect.Call`) for tasks.

How `model!` finds the part: as for replies today, the host supplies the scope's env at read time, and
the `Io` of an `each` item or a `focus` part reads through the same zoom (`get`) that its writes use
(`over`). `Lift` builds the scope's `Io` the way `Ctx.zoom` lifts replies.

### 3.2 Core: handlers and view nodes

`Ctx(s)` gets one field, `start! : Str, (Io(s) => {}) => {}`, and three methods. `Ctx.cancel!` exists
today (it drops a `debounce!`); it now also cancels the task with that key.

```roc
## Start `task!` after this handler. It sees the handler's write.
run! : Ctx(s), (Io(s) => Try({}, [Canceled, ..e])) => {}

## Start `task!` under `key`; the running task of this block with the
## same key is canceled first. Search as you type, autosave, debounce.
latest! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}

## Cancel the task of this block with `key` (and the `debounce!` with it).
cancel! : Ctx(s), Str => {}
```

`View` gets one variant, `Task(Out.Text(s), (Str, Io(s) => {}))` (a key hole and a task), lifted by `Lift`
like a `Sub`, and three constructors that `Html` and `Ui` re-export:

```roc
## A task that runs while this node is mounted (as a subscription does).
## It is canceled when the node goes: `show`/`switch` part, `each` item, window.
task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)

## A task with a key from the model. When `key(model)` changes, the
## running task is canceled and a new one starts with the new key.
task_of : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)

## Keep `lens` loaded from `key(model)`: `Loading` when the key changes,
## then `Ready` or `Failed`. A stale load is canceled, so it never writes.
load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
```

```roc
## core/Remote.roc: the state of a value that loads.
Remote(a, e) := [Idle, Loading, Ready(a), Failed(e)].{
	ready : Remote(a, e) -> Try(a, [NotReady])
}
```

A task's `Err` other than `Canceled` goes to standard error with `Str.inspect` and the task's path
(`"chat socket > typing alice"`). An error the user should see is written into the model (as `load` does).

### 3.3 Platform: `pf.Task` (generic, structured)

```roc
## Structured concurrency over `Io`. Every task body is a scope; `scope!`
## opens a narrower one. A child started with `spawn!` belongs to the current
## scope of the task that started it, and is canceled when that scope ends:
## no child outlives its scope. Awaiting a child you need is how you keep it.
Task :: [].{

	## A running child that gives an `a`.
	Fut(a) :: [Running(U64), Done(a)].{

		## Wait for the result. `Canceled` when the child or this task was
		## canceled. A child can be awaited any number of times.
		await! : Task.Fut(a) => Try(a, [Canceled])

		## Cancel the child (and its children). It ends at its next wait.
		cancel! : Task.Fut(a) => {}
	}

	## Start `child!` now, beside this task. Await it later.
	spawn! : Io(s), (Io(s) => a) => Task.Fut(a)

	## Run `body!` in a new scope. When it returns, the children it spawned
	## that still run are canceled and have ended.
	scope! : Io(s), (Io(s) => a) => a

	## Run all at once; the results in order. The first error cancels the
	## others and is the result. For partial results, let each child write
	## its part and return `Ok` for its failure too.
	all! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(List(a), [Canceled, ..e])

	## Run all at once; the first to end gives the result (an `Ok` or an
	## `Err`), the others are canceled.
	race! : Io(s), List((Io(s) => Try(a, [Canceled, ..e]))) => Try(a, [Canceled, ..e])

	## `child!`, or `TimedOut` after `ms` ms (then `child!` is canceled, its
	## request with it).
	timeout! : Io(s), U64, (Io(s) => Try(a, [Canceled, TimedOut, ..e])) => Try(a, [Canceled, TimedOut, ..e])
}
```

`all!`, `race!` and `timeout!` are about 15 lines of Roc each over `spawn!`, `scope!`, `await!` and
the hosted `first!` (`.tmp/conc2/platform/Task.roc`). `Done(a)` is the scripted mode: children run in
order on the caller's stack, so the combinators work under `Io.scripted` with no host.

Hosted functions of the platform (`Host.roc`; a type variable only inside a `Box`, as B verified for the type
check and as the wasm host already drops erased callables):

```roc
call! : U32, U64, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }
write! : U32, Box((Box(m) -> Box(m))) => {}       # block, write
model! : U32 => Box(m)                            # block (the host adds a reference)
start! : U32, Str, Box(({} => {})) => {}          # block (used by handlers), key, task
cancel_key! : U32, Str => {}
spawn! : Box(({} => Box(({} -> a)))) => U64      # child of the current scope; result as a thunk
join! : U64 => U16                                # 3 done, 2 canceled
take! : U64 => Box(({} -> a))                     # the result (incref: can be taken again)
first! : List(U64) => U64                         # index of the first to end
cancel! : U64 => {}
scope_open! : {} => U64
scope_close! : U64 => {}                          # cancel the children still running, wait for them
ws! : U32, U64, U64, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }
```

### 3.4 Platform: `pf.WebSocket` (roc-websocket over host-owned connections)

```roc
## The host owns the wire: TCP, TLS, the opening handshake, frames, masking,
## Pong answers, the closing handshake, and a bounded inbound queue of whole
## messages. A connection is a handle; every call returns it unchanged, so it
## can be stored in the model and used from any handler or task.
## A connection belongs to the task that opened it, and closes (1001) when
## that task ends. `receive!` and `receive_within!` wait, so they run in a
## task; the other calls never wait.
WebSocket :: [].{
	Conn :: { id : U64 }.{
		send! : WebSocket.Conn, Ws.Message => Try(WebSocket.Conn, WebSocket.Error)
		receive! : WebSocket.Conn => Try((WebSocket.Conn, Ws.Message), WebSocket.Error)
		close! : WebSocket.Conn, U16, Str => Try(WebSocket.Conn, WebSocket.Error)
		receive_within! : WebSocket.Conn, U64 => Try((WebSocket.Conn, [Message(Ws.Message), TimedOut]), WebSocket.Error)
		ping! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		pong! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		buffered_amount! : WebSocket.Conn => Try(U64, WebSocket.Error)
	}

	## `Canceled`: the task that waited was canceled (a message that arrives
	## stays queued for the next `receive!`).
	Errors : [Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)]
	Error : Ws.Error(WebSocket.Errors)

	## Everything this platform offers, as roc-websocket feature records.
	Ops : Ws.Core(WebSocket.Conn, WebSocket.Errors, Ws.ReceiveWithin(WebSocket.Conn, WebSocket.Errors,
		Ws.Ping(WebSocket.Conn, WebSocket.Errors, Ws.Pong(WebSocket.Conn, WebSocket.Errors,
		Ws.Buffered(WebSocket.Conn, WebSocket.Errors, {})))))
	ops : WebSocket.Ops

	## Open a connection owned by the task of `io`.
	connect! : Io(s), Ws.ConnectRequest => Try(Ws.Opened(WebSocket.Conn), WebSocket.Error)

	## `Ws.Connect` for generic code.
	connector : Io(s) -> Ws.Connect(WebSocket.Conn, WebSocket.Errors, {})
}
```

Generic roc-websocket code (`Ws.drive!`, `Ws.messages`, `Ws.close_and_wait!`, any function over
`Ws.Core(c, e, r)`) runs on these connections unchanged; the chat app has a check of that.

## 4. Semantics

### 4.1 Ownership (the structured-concurrency invariant)

| Started by | Owner | Ends when |
|---|---|---|
| `task(name, t)` in a view | its node's block (the mounted `show`/`switch` part, `each` item, window) | the block is freed |
| `task_of(key, t)` / `load` | its node's block | the block is freed, or `key(model)` changes (a new task starts with the new key) |
| `ctx.run!` / `ctx.latest!(key)` | the handler's block (the scope of replies today) | the block is freed; `latest!` with the same key; `ctx.cancel!(key)` |
| `io.run!` / `io.latest!(key)` / `Task.spawn!` | the current scope of the running task | that scope ends (the task body returns, or `Task.scope!` returns); `latest!` with the same key; `io.cancel!(key)`; `fut.cancel!()` |
| `Task.all!` / `race!` / `timeout!` | a scope of the call | the call returns |

No task outlives its owner, and every task is reachable from a mounted block. A WebSocket connection is
owned by the task that opened it.

### 4.2 Writes, reads and ordering

1. `write!` is applied to the model at once (the host holds the one model box, so it is in place) through
   the scope's lens, with the env at write time; a write for a freed block is dropped, a moved item
   still gets it (as replies today).
2. Only one piece of Roc code runs at a time. A task's code between two waits is atomic with respect to
   handlers and to other tasks.
3. Writes apply in program order; completions resume tasks in completion order (FIFO).
4. A handler's write is applied before any task it started runs, so the task's `read!` sees it.
5. After a write, before the next fiber resumes, the host re-checks the keys of mounted `task_of`
   nodes. So a task made stale by a write never resumes after that write; with rule 6 below, its
   writes cannot land.
6. A canceled task's `write!`, `run!`, `latest!` and `spawn!` are dropped; its waits give `Canceled`
   at once. `read!` still works.
7. Rendering: one frame per loop turn after the writes of that turn (DVUI redraws only on change).

### 4.3 Cancellation

- Cancel marks the task and all its descendants (bottom-up). A task parked on a timer resumes at once
  with status 2. An HTTP op is canceled through its `std.Io` future (`Io.Threaded` interrupts the
  blocking syscall); its connection is not returned to the pool. A WebSocket `receive!` resumes with
  `Canceled` and the message, if one arrives, stays queued: nothing is lost.
- The canceling code does not wait, except `Task.scope!`, `all!`, `race!` and `timeout!`, which return
  only when their children have ended. With rule 6 this is bounded: a canceled child's next wait
  returns at once.
- Watchdog: a canceled task that waits 100 more times, or runs 100 ms without ending, is abandoned (its
  stack is reclaimed, its Roc allocations leak, a line is logged). A runaway task cannot keep a closed
  view alive.
- No shielding from cancellation: cleanup that needs I/O (closing a socket) is the host's job.

### 4.4 Errors, crashes, limits

| Event | Result |
|---|---|
| Task ends `Err(Canceled)` | Quiet |
| Task ends with another `Err` | `eprint` of the task path and `Str.inspect(err)`; the debug overlay counts it |
| `crash`, `roc_crashed`, stack overflow in a task | The task and its ancestors up to the root task of that tree (the one a view node or handler started) are abandoned; their scopes' children are canceled; one log line with the path and message. The app runs on. A `fut.await!()` never sees a crash: the awaiting parent is part of the abandoned tree |
| Guard-page hit while the host allocator was running on that fiber | Fatal (the allocator state may be torn). The allocator canary (sp against the fiber's limit plus a 64 KiB margin, checked in `roc_alloc`) turns most overflows into the graceful case before the guard |
| `crash` in a handler or a hole (main stack) | Fatal, as today |
| More than `max_tasks` live tasks (default 10,000; `vm.max_map_count` allows about 32,000 stacks) | The start is refused: logged, and it behaves as a task canceled at once (`await!` gives `Canceled`) |
| `receive!` called on the main stack (a handler) | Crash with "WebSocket.receive! waits: call it in a task" |
| Shutdown | Cancel all tasks, run the loop up to 2 s, abandon the rest, flush stdout and stderr, exit |

### 4.5 Fairness and frame pacing

Scheduling is cooperative, as in a JavaScript event loop. Each loop turn resumes runnable fibers for at
most 8 ms, then renders; the rest run next turn. `io.yield!()` puts the task at the back of the run
queue: it returns at once while the turn has budget, else after the frame. The debug host reports any
single resume over 50 ms with the task path. A burst of 1,000 WebSocket messages therefore shows
progressively and never freezes input.

## 5. Host model (Zig 0.17, Linux first)

### 5.1 Threads

| Thread | Owns and runs | Touches Roc memory |
|---|---|---|
| UI (main) | SDL3 and DVUI, the retained tree, the model box, all Roc code, the task table, the timer heap, every fiber stack | Yes, the only one |
| Worker pool (`std.Io.Threaded`, `concurrent_limit` 64, 1 MiB thread stacks) | DNS, connect, TLS handshake, one HTTP exchange (`std.http.Client`, shared, keep-alive), file reads; above the limit ops queue in the host | No: host buffers only |
| One reader thread per WebSocket (outside the pool) | Blocking read, frame parse, UTF-8 check, message assembly into the connection's inbound queue, Pong replies, keepalive Pings | No |
| One writer drain per WebSocket (a pool op while its queue is non-empty) | Mask and write queued frames; a per-connection mutex orders it with the reader's Pongs | No |
| stdin reader, stdout/stderr writer | Lines in; queued bytes out, so a blocked pipe never stalls the UI | No |

A completion is a record (task id, status, num, bytes in the host allocator) pushed onto a lock-free
MPSC stack; the worker then calls `dvui.refresh(win, @src(), null)` (thread-safe; it pushes an SDL
event). On resume the UI thread copies bytes into a Roc `Str` or `List(U8)`: one memcpy.

### 5.2 One loop turn

```
1. wait: dvui waitTime / SDL_WaitEventTimeout(min(next timer, animation); 0 if runnable fibers)
2. input -> DVUI walk -> queued Roc handlers run in order (main stack); each handler's write applies,
   then its started tasks become runnable (rule 4)
3. refresh the task_of keys if a handler wrote: stale tasks canceled, new ones runnable
4. drain completions (reverse the stack for FIFO) and due timers -> their tasks runnable
5. resume runnable fibers until each waits or ends, 8 ms budget; after each write, re-check task_of keys
   before the next resume (rule 5)
6. if a write happened: refresh holes (render law, as today) -> frame
```

### 5.3 Fibers

| Item | Choice |
|---|---|
| Switch | `std.Io.fiber.contextSwitch` (sp, fp, pc saved; all else clobbered), always through one `noinline fn switchTo(from, to)`; a naked entry trampoline as `Uring.zig:1404`. 26 ns per resume+yield pair (B) |
| Stack | `mmap(8 MiB + 256 KiB, PROT_NONE, MAP_PRIVATE \| MAP_ANONYMOUS \| MAP_NORESERVE)`, then `mprotect` the top 8 MiB read-write; the bottom 256 KiB is the guard. A platform option sets the size |
| Pool | Up to 64 free stacks; `madvise(MADV_DONTNEED)` on release above the first 64 KiB |
| Cost | B measured 72 to 82 KB RSS per parked task of 300 Roc frames; 0 leaked allocations across 1,000 interleaved tasks |
| Overflow | SIGSEGV handler on a `sigaltstack`. Fault address in the running fiber's guard: if the fiber is inside `roc_alloc`/`roc_dealloc` (a flag the wrappers set), fatal; else mark the task crashed and point the saved context at the scheduler's abandon trampoline (the fiber is never resumed, so no Roc frame runs again on that stack). Any other fault re-raises |
| Debugging | A host flag runs each task to completion on the main stack, one at a time (no concurrency), for debuggers and sanitizers |
| Windows later | `CreateFiber`/`SwitchToFiber`; the Roc API does not change |

### 5.4 Task table

```
Task { fiber, block, key, scope_stack (ids), parent_scope, state: runnable | waiting(op) | done | canceled | abandoned,
       result: erased thunk Box({} -> a) or none, path (for logs) }
Scope { id, owner task, children (task ids), keys -> task id }
```

`start!` from a handler attaches to the block's root scope; from a task, to the innermost open scope of
the running task. `take!` increfs the stored thunk, so a `Fut` can be awaited more than once; the host
drops results nobody took with `decrefErasedCallable` when the scope ends.

### 5.5 WebSocket wire

- Connect (`ws!` kind 20, a wait): worker does DNS, TCP, TLS (`std.http.Client.connect(host, port, .tls)`
  gives a connection with reader and writer, B verified), writes the RFC 6455 upgrade (16 random key
  bytes, `Sec-WebSocket-Protocol`, extra headers), checks the 101 and `Sec-WebSocket-Accept`
  (`std.crypto` SHA-1 and base64). About 150 lines.
- Frames: about 300 lines of Zig, written from roc-websocket's `Frame` and `Protocol` (same rules:
  fragments, control frames inside fragments, 1002 on protocol errors, 1009 over `max_message`,
  1007 on invalid UTF-8).
- Inbound queue: bounded (1,024 messages or 16 MiB); at the limit the reader stops reading and TCP
  flow control pushes back on the server.
- Keepalive: Pongs answered by the reader at once, whatever Roc is doing. A Ping every 30 s of
  silence; no Pong within 30 s closes with 1006 (`Closed({ by: Transport, .. })`), which an app's
  reconnect loop handles.
- `send!` (kinds 21, 22) encodes and queues; it never waits. `buffered_amount!` is the queue size: the
  backpressure signal for senders.
- The connection closes (1001) when its owner task ends; later calls give `Closed`.

## 6. The apps

The four apps below type-check (`tools/roc/roc check`, no errors, no warnings) against the stubs in
`.tmp/conc2/`: `core` (the core additions: `Io`, `Ctx`, `Remote`, plus the real `Lens`), `ui` (a stand-in
for `packages/ui` with `task`, `task_of`, `load`), and `platform` (`Task`, `WebSocket`, `Host`, `main.roc`),
with the real roc-websocket 0.0.7 unmodified. The widgets are stand-ins; the concurrency code does not
depend on them.

### 6.1 (a) Dashboard: five fetches at once, each panel as it arrives, then the total

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import ui.Ui
import pf.Task

# (a) Five sources load at once. Each panel shows as soon as its source
# answers; the total shows when all have answered. "Reload" restarts the whole
# load: the running one is canceled with its requests.
State : [Waiting, Loaded(U64), Failed(Str)]

Panel : { url : Str, state : State }

Model : { panels : List(Panel), total : Str, round : U64 }

urls : List(Str)
urls = ["https://stats.example.com/eu", "https://stats.example.com/us", "https://stats.example.com/asia", "https://stats.example.com/africa", "https://stats.example.com/oceania"]

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { panels: urls.map(|url| { url, state: Waiting }), total: "", round: 0 }

set_state : Model, Str, State -> Model
set_state = |m, url, state| { ..m, panels: m.panels.map(|p| if p.url == url { ..p, state } else p) }

## One source, with its own 5 s deadline. It writes its panel when it ends
## and gives its count (0 when it failed), so one failure costs one panel.
panel! : Io(Model), Str => Try(U64, [Canceled])
panel! = |io, url| {
	got = Task.timeout!(io, 5_000, |c| c.get_text!(url))
	(state, count) =
		match got {
			Ok(body) =>
				match U64.from_str(body.trim()) {
					Ok(n) => (Loaded(n), n)
					Err(_) => (Failed("not a number"), 0)
				}
			Err(Canceled) => return Err(Canceled)
			Err(TimedOut) => (Failed("timed out"), 0)
			Err(other) => (Failed(Str.inspect(other)), 0)
		}
	io.write!(|m| set_state(m, url, state))
	Ok(count)
}

## All five at once, then the total.
load_all! : Io(Model) => Try({}, [Canceled])
load_all! = |io| {
	io.write!(|m| { ..m, panels: m.panels.map(|p| { ..p, state: Waiting }), total: "loading..." })
	counts = Task.all!(io, urls.map(|url| |c| panel!(c, url)))?
	sum = counts.fold(0.U64, |a, b| a + b)
	io.write!(|m| { ..m, total: "total: ${sum.to_str()} visits" })
	Ok({})
}

line : Panel -> Str
line = |p|
	match p.state {
		Waiting => "${p.url}: ..."
		Loaded(n) => "${p.url}: ${n.to_str()}"
		Failed(why) => "${p.url}: failed (${why})"
	}

view : Ui(Model)
view =
	Ui.col(
		[
			# Keyed by the round: a new round cancels the running load and starts one.
			Ui.task_of(|m| m.round.to_str(), |_, io| load_all!(io)),
			Ui.button("Reload", |m, _ctx| { ..m, round: m.round + 1 }),
			Ui.lines(|m| m.panels.map(line)),
			Ui.text_of(|m| m.total),
		],
	)
```

Declarative alternative: each panel item holds its own `load(|p| p.url, ...)` inside an `each`; all five
start when the list mounts, and the total is a hole over the model. The imperative form above is shown
because "the total when all are in" is one line after `Task.all!`.

### 6.2 (b) Chat: two permanent websockets, HTTP history, typing timers

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
	ws: "/home/george/dev/Karakatiza666/roc-websocket/src/main.roc",
}

import core.Io
import core.Ctx
import ui.Ui
import pf.Task
import pf.WebSocket
import ws.Ws

# (b) Chat: two websockets open for the life of the screen (messages and
# presence), each reconnecting with a growing delay; the history over HTTPS at
# the same time; "x is typing" for 3 s after x's last typing event; our own
# typing state ends 2 s after our last key.
Link : [Offline, Online(WebSocket.Conn)]

Model : {
	messages : List(Str),
	draft : Str,
	typing : List(Str),
	me_typing : Bool,
	status : Str,
	chat : Link,
	presence : Link,
}

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { messages: [], draft: "", typing: [], me_typing: Bool.False, status: "connecting", chat: Offline, presence: Offline }

api : Str
api = "chat.example.com"

## Keep a socket open. `session!` runs while it is connected and gives how
## the connection ended. Reconnects after 0.5 s, doubling up to 30 s.
## Ends only when canceled (its view node goes, or the app quits).
keep_open! : Io(Model), Str, (Model, Link -> Model), (Io(Model), WebSocket.Conn => WebSocket.Error) => Try({}, [Canceled])
keep_open! = |io, url, set_link, session!| {
	var $backoff = 500.U64
	while Bool.True {
		match WebSocket.connect!(io, { url: url }) {
			Ok(opened) => {
				$backoff = 500
				io.write!(|m| set_link(m, Online(opened.conn)))
				ended = session!(io, opened.conn)
				io.write!(|m| set_link(m, Offline))
				if ended == Canceled {
					return Err(Canceled)
				}
			}
			Err(Canceled) => return Err(Canceled)
			Err(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = ($backoff * 2).min(30_000)
	}
}

## Receive until the connection ends; each text goes to `on_text!`.
pump! : Io(Model), WebSocket.Conn, (Io(Model), Str => {}) => WebSocket.Error
pump! = |io, conn, on_text!| {
	while Bool.True {
		match conn.receive!() {
			Ok((_, Text(text))) => on_text!(io, text)
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

## The chat socket: each message is a line "user\ttext".
chat_socket! : Io(Model) => Try({}, [Canceled])
chat_socket! = |io|
	keep_open!(
		io,
		"wss://${api}/ws/chat",
		|m, link| { ..m, chat: link },
		|c, conn| pump!(c, conn, |i, text| i.write!(|m| { ..m, messages: m.messages.append(text.replace_each("\t", ": ")) })),
	)

## The presence socket: "typing\tuser" events, and our heartbeat every 20 s
## for as long as this connection lives (a scope: it stops with the connection).
presence_socket! : Io(Model) => Try({}, [Canceled])
presence_socket! = |io|
	keep_open!(
		io,
		"wss://${api}/ws/presence",
		|m, link| { ..m, presence: link, typing: [] },
		|c, conn|
			Task.scope!(
				c,
				|s| {
					_beat = Task.spawn!(s, |h| heartbeat!(h, conn))
					pump!(s, conn, on_presence!)
				},
			),
	)

heartbeat! : Io(Model), WebSocket.Conn => Try({}, [Canceled])
heartbeat! = |io, conn| {
	while Bool.True {
		io.sleep!(20_000)?
		_ = conn.send!(Text("alive"))
	}
}

## "x is typing" for 3 s after x's last event: one timer for each user, and a
## new event replaces the user's timer (latest wins).
on_presence! : Io(Model), Str => {}
on_presence! = |io, text|
	match text.split_first("\t") {
		Ok({ before: "typing", after: user }) => {
			io.write!(|m| if m.typing.contains(user) m else { ..m, typing: m.typing.append(user) })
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

## The history, once, over HTTPS, at the same time as the sockets connect.
history! : Io(Model) => Try({}, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
history! = |io| {
	body = io.get_text!("https://${api}/api/history?limit=50")?
	old = body.split_on("\n").drop_if(|l| l == "").map(|l| l.replace_each("\t", ": "))
	io.write!(|m| { ..m, messages: old.concat(m.messages), status: "ready" })
	Ok({})
}

## A handler sends at once: `send!` never waits, so no task is needed.
send_draft! : Model, Ctx(Model) => Model
send_draft! = |m, _ctx|
	match m.chat {
		Online(conn) =>
			match conn.send!(Text(m.draft)) {
				Ok(_) => { ..m, draft: "", me_typing: Bool.False }
				Err(err) => { ..m, status: "not sent: ${Str.inspect(err)}" }
			}
		Offline => { ..m, status: "offline: not sent" }
	}

## Typing: tell the others on our first key, and end our typing state 2 s
## after our last key.
typed! : Model, Str, Ctx(Model) => Model
typed! = |m, text, ctx| {
	if !m.me_typing {
		match m.presence {
			Online(conn) => {
				_ = conn.send!(Text("typing\tme"))
				{}
			}
			Offline => {}
		}
	}
	ctx.latest!(
		"me typing",
		|io| {
			io.sleep!(2_000)?
			io.write!(|x| { ..x, me_typing: Bool.False })
			Ok({})
		},
	)
	{ ..m, draft: text, me_typing: Bool.True }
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
			Ui.row([Ui.input(|m| m.draft, typed!), Ui.button("Send", send_draft!)]),
		],
	)

# Generic roc-websocket code runs on this platform's connections unchanged.
_echo_once! : WebSocket.Conn => Try(WebSocket.Conn, Ws.Error(WebSocket.Errors))
_echo_once! = |conn| {
	(conn2, msg) = (WebSocket.ops.receive!)(conn)?
	(WebSocket.ops.send!)(conn2, msg)
}
```

What each piece uses: three `task` nodes (history and both sockets start at once and run concurrently);
`keep_open!` is a plain loop with backoff (retry needs no API); `Task.scope!` ties the heartbeat child to
one connection; `io.latest!` per user is the restartable typing timer; `ctx.latest!` is our own typing
debounce; `conn.send!` runs directly in handlers because it never waits.

### 6.3 (c) Debounced search with cancellation

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import core.Remote
import ui.Ui

# (c) Search as you type: 250 ms after the last key, search. A new query
# cancels the old task, in its sleep (that is the debounce) or in its request
# (aborted on its worker); a canceled task's writes are dropped, so a stale
# response can never land. No request ids, no AbortController.
SearchErr : [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8]

Model : { query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { query: "", hits: Idle, other: "", other_hits: [] }

hits_lens : Lens(Model, Remote(List(Str), SearchErr))
hits_lens = Lens.new(|m| m.hits, |m, f| { ..m, hits: f(m.hits) })

search! : Str, Io(s) => Try(List(Str), SearchErr)
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		body = io.get_text!("https://search.example.com/?q=${q}")?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

show : Remote(List(Str), SearchErr) -> List(Str)
show = |r|
	match r {
		Idle => []
		Loading => ["searching..."]
		Ready(hits) => hits
		Failed(err) => ["error: ${Str.inspect(err)}"]
	}

view : Ui(Model)
view =
	Ui.col(
		[
			# Declarative: the hits are a load of the query.
			Ui.input(|m| m.query, |m, s, _ctx| { ..m, query: s }),
			Ui.load(|m| m.query, hits_lens, search!),
			Ui.lines(|m| show(m.hits)),
			# Imperative: the handler starts the task under a key; the next
			# key press replaces it, "Stop" cancels it.
			Ui.input(
				|m| m.other,
				|m, s, ctx| {
					ctx.latest!(
						"search",
						|io| {
							hits = search!(s, io)?
							io.write!(|x| { ..x, other_hits: hits })
							Ok({})
						},
					)
					{ ..m, other: s }
				},
			),
			Ui.button(
				"Stop",
				|m, ctx| {
					ctx.cancel!("search")
					m
				},
			),
			Ui.lines(|m| m.other_hits),
		],
	)
```

### 6.4 stdio

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import ui.Ui

# stdio: each line of standard input goes into the model and back to
# standard output upper-cased, while the window stays live.
Model : { lines : List(Str), eof : Bool }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { lines: [], eof: Bool.False }

stdin! : Io(Model) => Try({}, [Canceled])
stdin! = |io| {
	while Bool.True {
		match io.read_line!() {
			Ok(line) => {
				io.print!(line.with_ascii_uppercased())
				io.write!(|m| { ..m, lines: m.lines.append(line) })
			}
			Err(Eof) => {
				io.write!(|m| { ..m, eof: Bool.True })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
		}
	}
}

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("stdin", stdin!),
			Ui.lines(|m| m.lines),
			Ui.text_of(|m| if m.eof "end of input" else ""),
		],
	)
```

### 6.5 Task logic with no host (built and run)

`.tmp/conc2/core/tasktest.roc` runs `search!` of 6.3 on `Io.scripted` as a plain headerless program:

```roc
import Io

search! : Str, Io(s) => Try(List(Str), [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		body = io.get_text!("https://search.example.com/?q=${q}")?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

main! = |_args| {
	io = Io.scripted({ query: "roc" }, [
		{ method: "GET", url: "https://search.example.com/?q=roc", status: 200, body: "roc-lang\nroc-ray\n" },
		{ method: "GET", url: "https://search.example.com/?q=down", status: 503, body: "" },
	])
	a = search!("roc", io)
	b = search!("zig", io)
	c = search!("down", io)
	q = io.read!(|m| m.query)
	echo!("${Str.inspect(a)} | ${Str.inspect(b)} | ${Str.inspect(c)} | read: ${q}\n")
	Ok({})
}
```

Output: `Ok(["roc-lang", "roc-ray"]) | Err(HttpErr(Network("no script entry"))) | Err(Status(503)) | read: roc`.

## 7. Why these choices (the contested ones)

### 7.1 WebSockets: host-owned wire over a Roc `Client`

| Criterion | Byte stream + roc-websocket `Client` (B) | Host-owned wire (chosen) |
|---|---|---|
| Ping while the app is busy | Answered only while the owning task sits in `receive!`; a pump that also awaits HTTP delays it | Answered by the reader thread at once |
| CPU on the UI thread | Every byte: header parse, payload copy, UTF-8 check, one fiber wake per read chunk | One wake per whole message, one memcpy |
| Cancel safety | A `receive!` canceled mid-frame (by `Task.timeout!`, a `race!`, a key change) drops the bytes read so far in that call: the connection desyncs | `receive!`/`receive_within!` cancel losslessly; the message stays queued |
| Sending from a handler | A `Sender` that frames and masks in Roc, then a raw write | `conn.send!` on the stored handle; never waits |
| Backpressure | Natural (Roc reads only when asked) | Bounded queue, then TCP flow control; `buffered_amount!` for sends |
| Same API on the web | No: a browser has no raw sockets, so the web platform would need the other design anyway | Yes: it is the browser WebSocket's model |
| New code | Byte-stream ops only; reuses the tested Roc package | About 450 lines of Zig plus tests |
| "Implement roc-websocket" | Uses its pure client | Implements its feature records (`Core`, `Connect`, `ReceiveWithin`, `Ping`, `Pong`, `Buffered`), the way its README says "a platform that hands out whole messages" does, as the Workers adapter does |

Later, as an addition: `Net.connect!` byte streams (`Ws.Bytes`, `Ws.Random`) so roc-websocket's
`Client.open!` also runs here, for `Frames`/`Poll` users and for raw TCP protocols. Its first use is a
differential test: the Roc `Client` as the oracle for the Zig framing on the same scripted server.

### 7.2 Futures, but scoped

`Task.spawn!` gives the "start now, await later" of promises, which is the most convenient form for
heterogeneous work. Unstructured futures are what A rejected; scoping removes that problem: a `Fut` is a
plain value, but its child is canceled when its scope ends, and awaiting it after that gives `Canceled`.
Nothing can keep a child alive past its scope, and nothing waits implicitly (a scope cancels the
children it was not asked to await, instead of blocking on them). `both!` is not needed:

```roc
history = Task.spawn!(io, history!)   # starts now
conn = connect!(io)?                  # meanwhile
lines = history.await!()?             # then
```

### 7.3 The generic part cannot be in core

A record field cannot be generic (A verified: "The type variable a is not declared in this scope"), and a
package cannot declare hosted functions. So `Io`'s fields are monomorphic and the generic combinators
call generic hosted functions from the platform module `Task`. The cost is `Task.all!(io, ...)` instead
of `io.all!(...)`. A where-clause `io` type would allow `io.all!` but puts constraints on every task
annotation in every app; rejected.

## 8. Patterns (all with the API above, no extra primitives)

| Pattern | How |
|---|---|
| Fan-out, show each as it arrives | `Task.all!` whose children `write!` their part and return `Ok` on failure (6.1); or one `load` per item |
| Race with a timeout | `Task.timeout!(io, ms, child!)`; `Task.race!` for mirrors |
| Background pump loop | A `task` node with a `while` loop over `receive!` or `read_line!` |
| Per-connection helper (heartbeat, outbox) | `Task.scope!` + `Task.spawn!` inside the reconnect loop (6.2) |
| Debounce | `ctx.latest!(key, \|io\| { io.sleep!(ms)?; ... })`, or `task_of`/`load` keyed by the input |
| Restartable timer | `io.latest!("typing ${user}", ...)` (6.2) |
| Retry with backoff | A loop with `io.sleep!($backoff)?` (6.2 `keep_open!`) |
| Cancel from the UI | `ctx.cancel!(key)`, or change a `task_of` key, or hide the node |
| Long computation | `io.yield!()?` in the loop |

## 9. Test strategy

| Level | Tool | Covers |
|---|---|---|
| Task logic | `Io.scripted(model, script)`: HTTP from a table, instant sleeps, `read!` of a fixed model, `Task` combinators in order. Runs in any Roc program, no host (6.5) | Parsing, error paths, which URLs, retry decisions |
| View plus tasks | `TestHost.tasks(h) : List(Str)`: the names and keys of the mounted task nodes for the current model (task nodes are in the view IR) | Which tasks a model runs; keys after a write (search key follows the query; reload round) |
| Races and timing | **Deterministic simulation host**: the desktop host built headless (`-Dgpu-headless`), real engine, real fibers and scheduler, a virtual clock, and a scripted world instead of the workers: HTTP routes with latencies (`GET /eu 200 "12" after 120ms`), WebSocket peers as timelines (`at 300ms send "typing\tbob"`), stdin lines. The driver types, clicks, `advance 250ms`, and checks the model, the frame dump, the sent messages and a golden trace of task events (start, wait, write, cancel, end). **Same-time completions are ordered by a seed**; a test runs seeds 1 to 20, so an ordering bug shows as a seed number to replay. Every run has a step limit and a wall-clock limit | Debounce, stale cancellation, reconnect backoff, typing timers, watchdog, crash propagation, ownership on unmount, backpressure |
| Fiber layer | Zig unit tests: resume from several call sites in one function (the B codegen hazard), Debug and ReleaseSafe; guard-page hit; allocator canary; 1,000 tasks with a crash in one | The low-level invariants |
| WebSocket wire | The Python echo and ping servers of roc-basic-cli-websocket against the headless host: 3 connections at once, a Ping while Roc is busy, a close from either side, cancel during `receive!` loses nothing, `wss://` on a local TLS server; later the differential test against roc-websocket's `Client` (7.1) | Framing, handshake, keepalive |
| Release smoke | Real HTTPS and a public echo WebSocket | TLS, CA bundle, real timers |

## 10. Where the code lives, and the web platform

| Place | New or changed |
|---|---|
| `packages/core` | `Io.roc` (new); `Remote.roc` (new); `Ctx`: field `start!`, methods `run!`, `latest!`, `cancel!` extended; `View`: variant `Task`, constructors `task`, `task_of`, `load`; `Lift`: lift the `Io` with the zoom (as `Ctx.zoom` lifts replies); `TestHost.tasks`; `Template` (moved into core by the architecture round's C1): one op for a task node (mount, unmount, key hole) |
| `packages/ui`, `packages/html` | Re-export `task`, `task_of`, `load` |
| `platforms/gpu` | `Host.roc` (3.3), `Task.roc`, `WebSocket.roc`, `main.roc` (`io_for(block)`, `ctx_for(block)`); the Zig host: scheduler, fibers, workers, wire |
| `platforms/shpadoinkle` (block, wasm) | Keeps working unchanged at first: lowering a `Task` node there fails at start with a clear message until it is supported. Then: `call!` = today's JSPI `Host.wait!` plus status 2; `write!` = a new import that applies a boxed write now and marks the refresh; `model!` = the model box; `start!` = `runTask` in `runtime.js`; `Task` = the same module over JS-side `spawn`/`join`/`take`/`first` of JSPI tasks; `WebSocket` = the browser WebSocket (whole messages, `bufferedAmount`), the same semantics as 3.4. An app then moves between the platforms by its header |
| `Await` | Stays. `Ctx.spawn!(Await => (s -> s))` becomes a wrapper: run the task, write its result at the end |

Apps that use no task nodes pay one more `match` arm in the lowering on the web (the architecture round
measured +110 B for a comparable arm; measure again).

## 11. Ideas: kept and rejected

Kept, each paying for itself:

- Cancellation by ownership and by data (`task_of` keys): no tokens, no `AbortController`, no request ids.
- Dropped writes after cancel: stale responses are impossible by construction.
- `task`/`task_of` named after `text`/`text_of`; `run!`/`latest!`/`cancel!` the same on `Ctx` and `Io`.
- Every task body is a scope; `Task.scope!` only for loops.
- `take!` increfs the erased thunk, so `await!` is idempotent and a `Fut` is an ordinary value.
- `send!` never waits, so handlers send directly.
- Host-owned WebSocket = browser semantics = one `WebSocket` module on both platforms.
- Seeded orderings in the simulation host.

Rejected:

| Idea | Why not |
|---|---|
| Unscoped futures (a `Fut` that keeps its child alive) | Leaks work past its owner; scopes give the same convenience |
| `both!` | Two `spawn!`s and two `await!`s |
| `any!` (first success) | One more name; `race!` over children that turn failures into a long sleep, or a loop, covers the rare case. Revisit if apps want it |
| A `retry!` helper with a policy record | A loop is shorter than the policy record (6.2) |
| Channels, mailboxes, actors | The model is the shared state, `task_of` keys are the signal from UI to task, `latest!` is the mailbox of one; a socket task is an actor already |
| Batched writes applied at the end of a step | No gain over immediate writes plus one render per turn; loses read-your-writes |
| Cancellation shielding | The host does the cleanup that needs I/O (sockets close themselves) |
| Tasks as values (CPS, A section 8) | No backpassing in Roc; `?`, `var`, `for` stop at every `.then` |
| Roc tasks on `std.Io.Evented` fibers | No guard page, 60 MiB stacks, work stealing across threads, no net connect in Uring |
| An OS thread per task | Non-atomic refcounts, single-threaded allocator, one model box |
| `io.all!` by a where-clause `io` type | Constraints in every app annotation |
| A separate `Sender` type (B) | The handle is the sender |
| WebSocket byte stream in v1 (B) | 7.1; kept as a later addition |
| Crash isolated to the child (parent sees `Canceled`) | Hides bugs; a parent could retry a crashing child forever |

## 12. Open questions

| Question | Note |
|---|---|
| Stack probes in Roc's LLVM output | Not verified (A, B). A 256 KiB guard plus the allocator canary covers frames under 256 KiB. Build a Roc function with a frame over 4 KiB and look for probes |
| `std.crypto.tls.Client` read on one thread while another writes | Not verified (B). The design serializes writes with a per-connection mutex; a TLS 1.3 `KeyUpdate` read needs a write under that mutex. Test it |
| Generic hosted functions at run time | Type-checked (A, B, here), not yet run. Build a 50-line native test platform first (`spawn!`/`take!`, the erased-thunk ABI and its drop) |
| `Remote` while reloading | `Loading` drops the old value; apps that want to keep showing it may want `Reloading(a)`. Decide after the first real app |
| `model!` env plumbing for `read!` in an `each` item | The host supplies the env at read time (as for writes); confirm in the engine. A could make it root-only in v1 |
| Bounded stdout queue | Unbounded in v1 (with a warning above 16 MiB); a bound would make `print!` a wait |
| Binary stdin, files | `read_bytes!(n)` and file reads are new `call!` kinds; not needed by the three apps |
| A windowless CLI mode | An app whose view has no window could exit when its root tasks end; out of scope |
| High-rate feeds | If one wake per message is too many, a `drain!` that takes all queued messages at once (A) |
| SIGSEGV recovery | Redirecting the saved context to the abandon trampoline is safe only because the faulting fiber never resumes; if it proves fragile, make guard hits fatal and rely on the canary |

## 13. Files (gitignored scratch, `.tmp/conc2/`)

| Path | What |
|---|---|
| `core/` | `Io.roc`, `Ctx.roc` (task part), `Remote.roc`, `Lens.roc` (copied), `main.roc`; `tasktest.roc` (built and run) |
| `ui/` | `Ui.roc`: stand-in frontend with `task`, `task_of`, `load` |
| `platform/` | `main.roc`, `Host.roc`, `Task.roc`, `WebSocket.roc` |
| `apps/` | `dashboard.roc`, `chat.roc`, `search.roc`, `stdio.roc`: section 6 |
| `wsorig/` | roc-websocket 0.0.7 copy with a `Ws.messages` probe (section 2) |
