# Boink on the desktop: the GPU platform (final design)

Status: final design, 2026-11-19. This document replaces the round documents for implementers; they stay
as background (`round1-*.md`, `round2-*.md`, `round3-*.md`). Every Roc signature here is type-checked
(section 12). Toolchain: Zig 0.17.0 (`tools/zig/zig`), Roc nightly-2026-11-15-f25da45 (`tools/roc/roc`; nightly-2026-11-18-a520eed until 2026-11-20),
DVUI commit `9fa2a3f1f24f1c65a90864d9fca76c85c200d685` with its SDL3 backend.

Ids D1 to D11 and F1 to F12 are those of `round3-review.md`; C1 to C5 those of `round1-architecture.md`.
Read `docs/gpu/BRIEF.md` first: its machine rules (no `/tmp`, memory caps, no stress tests, no commits)
apply to every phase of section 13.

## Contents

1. Overview
2. Layers and packages
3. Core changes
4. The Roc API (Io, Task, HTTP, stdio, WebSocket, Remote and `load`, Ctx, view nodes, Dvui)
5. Semantics and rules
6. Host architecture
7. The roc-websocket adapter
8. Testing strategy
9. Build integration
10. Example apps
11. Resolved conflicts
12. Verification of this document
13. Implementation plan

---

> **Naming (user decision, 2026-11-19).** The desktop frontend is `packages/dvui`, module `Dvui`, package
> (release) name `boink-dvui`. Release names of the other layers: `packages/core` → `boink`,
> `packages/html` → `boink-html`, `platforms/web` (block platform) → `boink-signals`,
> `platforms/desktop` → `boink-desktop`. Directories other than `packages/dvui` keep their names. Roc
> header aliases cannot contain `-`, so apps keep short aliases (`core`, `html`, `dvui`, `pf`).

## 1. Overview

| Question | Answer |
|---|---|
| What is it | A second Boink backend: a native Linux desktop platform `platforms/desktop` (Roc modules plus a Zig host) and a frontend package `packages/dvui`. The app contract is the block platform's: `init!`, `view`; views are `View(Model)` built once, holes read the model, handlers are continuations |
| Rendering | DVUI (immediate mode) with its SDL3 backend. The host owns a **retained node tree**, patched by the same engine as the web host (templates, blocks, cells, keyed reconcile), and walks it into DVUI once per frame. Frames run only on input, wakeups, timers or animations: 0 % CPU when idle |
| Concurrency | **Tasks**: direct-style Roc functions `Io(s) => Try({}, [Canceled, ..e])`, each on its own stackful fiber on the UI thread. A task waits in place, changes the model with `io.write!(f)` (applied at once), reads it with `io.read!`, waits for it with `io.when!`. Every task has an owner (a view node, a handler's block, a scope); when the owner goes, the task is canceled and its later writes are dropped, so a stale result never lands. `Task.spawn!`/`await!` and `all!`/`race!`/`timeout!` give structured fan-out; `io.defer!` keeps "I am running" state honest |
| I/O | HTTP(S) on a `std.Io.Threaded` worker pool; one IO thread per WebSocket connection (poll on the socket and an eventfd, write queue, TLS record layer from the `tls-records` package); stdin and stdout threads. Results reach the UI thread through a completion queue that wakes the loop. Only the UI thread runs Roc |
| Portability | `Io(s)`, `Task` and `WebSocket` have the same shapes on the web: `call!` maps onto today's JSPI `Host.wait!`, the browser WebSocket has the same semantics. WASM is a later phase |

A complete small app (the upload queue, section 10, `examples/desktop/uploads.roc`):

```roc
## One row's upload. Its `Io` is the row: writes need no id; removing the row,
## "Cancel all" or the task's own `Failed` ends it. The defer frees the slot
## even if the task is canceled or crashes.
upload! : Io(Item) => Try({}, [Canceled])
upload! = |io| {
	io.defer!(|it| if (it.status == Running) { ..it, status: Failed("stopped") } else it)
	item = io.read!(|it| it)
	...
	io.write!(|it| { ..it, status: Done })
	Ok({})
}

## At most 3 uploads at once: promote the oldest `Queued` whenever a slot is free.
slots! : Io(Model) => Try({}, [Canceled])
slots! = |io| {
	while Bool.True {
		io.when!(|m| if (m.items.count_if(|it| it.status == Running) < 3 and m.items.any(|it| it.status == Queued)) Ok({}) else Err(Full))?
		io.write!(|m| { ..m, items: start_first(m.items) })
	}
}

row : View(Item)
row = Dvui.row([], [
	Dvui.text_of(line),
	Dvui.button([Dvui.on_click(retry)], [Dvui.text("Retry")]),
	Dvui.show(|it| it.status == Running, Dvui.task("upload", upload!)),
])
```

---

## 2. Layers and packages

| Layer | Path | Status | Contents |
|---|---|---|---|
| 2 core | `packages/core` | changed (section 3) | `View` (+ `node`, `task`, `task_of`, `load`: task nodes are `Sub` nodes, 3.1), `Lift` (passes its zoom to `Ctx.zoom`), `Ctx` (`send!` also starts tasks, + `access!`, `run!`, `latest!`), **`Io`** (new), **`Remote`** (new), **`Template`** (moved in from the block platform), `Lens` (+ `local`), `TestHost` (+ task nodes, `tasks`), `Out`, `Attr`, `Await` |
| 3 frontend | `packages/html` | unchanged API | Gets `task`, `task_of`, `load` re-exports in a later phase (they work through `core.View` today) |
| 3 frontend | **`packages/dvui`** (new) | new | Module `Dvui`: windows, containers, layout and style props, widgets, typed events, the structure combinators and the task nodes (section 4.9) |
| 1 platform | `platforms/web` | small change | Imports `core.Template`; `ctx_for` gets `access!` (a top-level function that fails with a clear message until the web gets `Io` tasks); the runtime rejects a subscription of kind `"task"` with a message |
| 1 platform | **`platforms/desktop`** (new) | new | Roc: `main.roc` (header, `io_for`, `ctx_for`), `Host.roc` (hosted functions, private), `Task.roc`, `WebSocket.roc`. Zig: `platforms/desktop/host/` (engine fork, tree, DVUI walk, fibers, scheduler, I/O). Target `x64glibc: { inputs: [app], output: Archive }` |

Dependency direction is unchanged: platform and frontends depend on core; apps use the same `core` URL as
the platform and the frontend, so all see one nominal `View`, `Ctx` and `Io`. An app moves between the
desktop and the web by its header and its frontend.

```
 app.roc ──▶ packages/dvui (Dvui) ──▶ packages/core (View, Lift, Lens, Ctx, Io, Remote, Template, TestHost)
    │                                   ▲
    └──▶ platforms/desktop (Task, WebSocket; main.roc, Host.roc) ──┘ ──▶ roc-websocket 0.0.7 (Ws)
                 │ roc build --target=x64glibc → app.a
                 ▼
         platforms/desktop/host (Zig) + DVUI + SDL3 ──zig build──▶ native executable
```

---

## 3. Core changes

All of them keep the block platform and the HTML frontend working: the stubs of section 12 type-check
`packages/html`, the block platform and six web examples (`todomvc`, `fetch`, `tasks`, `await`,
`promises`, `subs`) against the changed core, and the core and Dvui expects pass.

| Id | Change | Files | Web impact |
|---|---|---|---|
| C1 | Move `Template.roc` (lowering, `Template.Op`, `Template.Call`, op codes) into core. No new op: a task node lowers as a subscription (op 8, kind `"task"`; 3.1) | `packages/core/Template.roc` (from `platforms/web/Template.roc`, `import core.X` → `import X`); `packages/core/main.roc` exposes it; `platforms/web/main.roc`: `import core.Template`; regenerate the wasm glue | None for apps; sizes equal (round 1 measured TodoMVC 235,125 B and counter 101,725 B before and after) |
| C2 | **Dropped.** No `Effect.Call`. New platform operations are `Io.call!` kinds (5.3); handlers reach them through `ctx.run!` | — | — |
| C3 | `View.node : Str, List(Attr(s)), List(View(s)) -> View(s)`: an element with no HTML rule (no `tbody`) | `View.roc` | None (additive) |
| C4 | Docs: hole kinds are "11 property, 12 live widget state, 13 flag, 14 style"; `Sub` kinds and event names are a frontend/platform contract; `View.render` is the canonical tree print (HTML for `Html` views) | `Attr.roc`, `View.roc`, `Out.roc`, `docs/BOINK_SIGNALS.md` 4.2 | None |
| C5 | Later: `core.Event` with the generic handler constructors that `Html` and `Dvui` both define | — | Measure sizes first |
| C6 | **Tasks**: `Io.roc`, `Remote.roc` (new); `Ctx`: `send!` takes `Reply(effect, reply)` or `Task(task)` (the old `send_task!` field merged in), field `access!`, methods `run!`, `latest!`; `Ctx.cancel!` also cancels a task; `Ctx.zoom(ctx, z, d)` takes the `Lift` zoom; constructors `View.task`, `task_of`, `load` (task nodes are `Sub` nodes, no new variant); `TestHost.tasks`; `Io.of_task` | `Io.roc`, `Remote.roc`, `Ctx.roc`, `View.roc`, `Lift.roc`, `TestHost.roc`, `Template.roc`, `Await.roc`, `main.roc` | Every web app is 345 B to 572 B *smaller* than before phase 1 at `--opt=size` (implementation notes, phase 3 follow-up) |
| C7 | `Lens.local` (D10); `Lens.with_shared`'s parameter `local` renamed `loc` (it would shadow the new top-level name) | `Lens.roc` | None |

### 3.1 How a task node is represented, and why

A task node is a **subscription of kind `"task"`**: `Sub("task", "name key", On("task", 0, With(act)))`,
whose `act` calls `ctx.run!(task!)` and gives the model back unchanged. `task_of(key, task!)` is
`Switch(key, |k| <task node for k>)`: when the key changes, the switch replaces the node, so the old
node's block is freed (its task canceled) and the new one mounts (its task starts). So a task node needs
no new `View` variant, no new op, no new function type: lifting, lowering, rendering and the test host
handle it as a `Sub` (and a `Switch`), at no code cost. The first design (a `Task` variant, op 15) cost
0.6 KB to 1 KB in every web app for the extra `match` arms (implementation notes).

A platform that runs tasks calls the handler of a `"task"` subscription when its block mounts (event data
"") and cancels the tasks it started when the block is freed; while it calls it, `Host.start!` attaches
the new task to that node instead of to a handler's block. The block platform's runtime throws "task
nodes need the desktop platform" when it meets one.

The `Io` of a part (an `each` item, a `focus`) is not lifted as an `Io`: the `Ctx` of the part is
(`Ctx.zoom(ctx, z, d)` in `Lift.lift_act_with`, with the zoom that lifts holes and handlers), and core
builds a task's `Io` from that `Ctx` only when the task starts (`Io.of_task`):

```roc
# Ctx.zoom: one closure per part type for all task reads and writes. `lift_reply` is the
# closure that lifts replies; the env comes from the caller (Await kind 99) at each call.
access!: |env, mode, r| (z.get)((ctx.access!)(env, mode, lift_reply(r, z)), env, d),
```

### 3.2 `Io`'s four fields

```roc
Io(s) :: {
	call! : U32, U64, Str, List(U8) => Io.Answer,     # every host operation, by kind (5.3)
	write! : U32, (s, List(U64) -> s) => {},          # mode (0 now, 1 at scope end), write with the env
	model! : {} => (s, List(U64)),                    # the part and the env, now
	start! : Str, (Io(s) => {}) => {},                # start a task under a key ("" none)
}
```

They are monomorphic because a record field cannot be generic; the generic combinators live in the
platform's `Task` module (only a platform can declare generic hosted functions). The env (the index path
of the `each` items around the task's block) flows through `write!` and `model!` instead of being
captured at start, so a write that lands after a keyed move still reaches the moved item, as replies
do today. Core builds the `Io` of every `Ctx` task (`ctx.run!`, `ctx.latest!`, task nodes) with
`Io.of_task(aw, ctx.access!, start!)` (4.1, 4.7): `call!` is `Await` kind 100 + k, `write!` and `model!`
are `access!` with the env of Await kind 99, `start!` starts a child with `send!(Task(..))`. A platform
can still build an `Io` of its root model with `Io.new` (the desktop reply effects do). `Io.focus` gives
the `Io` of a lens.

---

## 4. The Roc API

Signatures are copied from the checked stubs (`.tmp/design/`, section 12). `##` lines are the doc
comments the real modules carry.

### 4.1 `core.Io`: the task capability

```roc
## The capability of a running task: a direct-style function that waits in
## place, on its own fiber.
##
## A task is `Io(s) => Try({}, [Canceled, ..e])`. It never holds the model:
## it changes it with `write!` (applied at once, shown in the next frame) and
## reads it with `read!` or waits for it with `when!`. Every wait is a
## cancellation point: once the task's owner (a view node, a handler's
## block, a key, a scope) cancels it, the wait gives `Err(Canceled)` and `?`
## unwinds the task. After that its writes, prints and starts are dropped,
## so a stale task can never change the model. Only `defer!` writes survive.
Io(s) :: { call!, write!, model!, start! }.{   # fields: 3.2

	## The answer of one host operation (`call!`): status, number, text, bytes.
	## Status 2 means canceled for every kind that waits.
	Answer : { status : U16, num : U64, text : Str, body : List(U8) }

	# ---- the model

	## Change the model now. The next frame shows it. Dropped when this task
	## was canceled, also when this very write made the task stale.
	write! : Io(s), (s -> s) => {}

	## Apply `f` when the current scope ends, however it ends: it returns, it
	## is canceled, or a task in it crashes. Dropped only when the part it
	## writes is gone (its `each` item was removed). For the state that says
	## "this is running" (a status, a slot, a badge), so a cancel never leaves
	## it stale. Defers of one scope apply last first.
	defer! : Io(s), (s -> s) => {}

	## Read the model now through `f`. Keep what `f` gives, not the model.
	read! : Io(s), (s -> a) => a

	## Wait until `f` of the model is `Ok`, and give its value. Returns at once
	## when it already is; else `f` runs again after each write to the model
	## (level-triggered: it sees the model after a write, not every value in
	## between). For a task that follows the model without being restarted:
	## a socket that syncs its subscriptions, a scheduler that fills free
	## slots, a submit that waits for checks.
	when! : Io(s), (s -> Try(a, e)) => Try(a, [Canceled])

	## The `Io` of a part: writes and reads go through `lens`. Inside an
	## `each` item, use the item's own `Io` (the task node's), not a lens to
	## a list index: an index lens writes the wrong row after a removal.
	focus : Io(s), Lens(s, a) -> Io(a)

	# ---- time

	## Wait `ms` milliseconds.
	sleep! : Io(s), U64 => Try({}, [Canceled])

	## Let the frame render and the other tasks run, then go on. Returns at
	## once while this loop turn has budget left. For a long computation.
	yield! : Io(s) => Try({}, [Canceled])

	## Milliseconds since the Unix epoch (virtual in the simulation host).
	now! : Io(s) => I64

	# ---- more tasks

	## Start `task!` beside this one. It belongs to the owner of this task's
	## tree (the view node's block, or the handler's block), not to this task:
	## it keeps running after this task ends. Fire and forget.
	run! : Io(s), (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Start `task!` under `key`, owned as `run!`. The task with the same key
	## in the same key table (this item, or the top level) is canceled first:
	## the latest wins. Handlers (`ctx.latest!`) share that table.
	latest! : Io(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Cancel the task with this key in this key table, if it runs.
	cancel! : Io(s), Str => {}

	## Flush standard output and error, cancel every task, quit with `code`.
	## For tool mode (a pipe in, a pipe out, a progress window).
	exit! : Io(s), U8 => {}

	# ---- tests

	## For tests, with no host: HTTP answers from `script` (first entry with
	## the method and URL; `Network("no script entry")` when none), sleeps and
	## yields return at once, `read!` sees `model`, writes are dropped, a
	## `when!` that is not true at once gives `Canceled` (no writes happen),
	## started tasks do not run, `Task` combinators run their children in order.
	scripted : s, List({ method : Str, url : Str, status : U16, body : Str }) -> Io(s)

	# ---- for platforms and core
	new : { call! : ..., write! : ..., model! : ..., start! : ... } -> Io(s)
	## For core `Ctx`: the `Io` of a direct-style task (`Ctx.send!(Task(..))`):
	## `call!` kind k is `Await` kind 100 + k (answer packed: body, text, num in
	## 8 bytes, text length in 4 bytes, little endian), kind 99 gives the env of
	## the task's block (8 bytes per index); `access!(env, mode, reply)` applies
	## `reply` (mode 0 now, 1 at scope end, 2 not at all) and gives the part.
	of_task : Await, (List(U64), U32, Out.Reply(s) => s), (Str, (Io(s) => {}) => {}) -> Io(s)
	op! : Io(s), U32, U64, Str, List(U8) => Io.Answer           ## one host operation by kind
	write_at! : Io(s), (s, List(U64) -> s) => {}               ## a write that gets the env (Out.Reply)
	is_scripted! : Io(s) => Bool                                ## combinators run children in order
}
```

### 4.2 HTTP

HTTP is a value, `Http` (`packages/core/Http.roc`): `Http.get(url).send!(io, Http.as_text)`. `send!` is a wait that
gives `Try(a, Http.Error)`; canceling the task aborts the request. A 4xx or 5xx is `HttpErr(Status(response))` for the
expectations that read a body, and a response for `Http.response`.

HTTPS uses the system CA bundle (`/etc/ssl/certs/ca-certificates.crt`, loaded at the first HTTPS
request); the environment variable `BOINK_CA_FILE` adds a PEM file (tests use it for their self-signed
server). Redirects are followed (`std.http.Client`, up to 3). Upload progress is later (D11).

### 4.3 stdio (part of `Io`)

```roc
	## The next line of standard input, without its line end.
	read_line! : Io(s) => Try(Str, [Eof, Canceled])

	## Write `text` and a line end to standard output. Queued: it never
	## waits, and lines keep their order. Dropped after cancel.
	print! : Io(s), Str => {}

	## The same, to standard error.
	eprint! : Io(s), Str => {}
```

A canceled `read_line!` loses nothing: the line stays queued for the next reader.

### 4.4 `pf.Task`: structured concurrency (platform module)

```roc
## Structured concurrency over `Io`. Every task body is a scope; `scope!`
## opens a narrower one. A child started with `spawn!` belongs to the current
## scope of the task that started it, and is canceled when that scope ends:
## no child outlives its scope. Awaiting a child you need is how you keep it.
Task :: [].{

	## A running child that gives an `a`.
	Fut(a) :: [Running(U64), Done(a)].{

		## Wait for the result: the child's own `Try`, with `Canceled` when the
		## child or this task was canceled. Any number of times.
		await! : Task.Fut(Try(a, [Canceled, ..e])) => Try(a, [Canceled, ..e])
	}

	## Start `child!` now, beside this task. Await it later.
	spawn! : Io(s), (Io(s) => Try(a, [Canceled, ..e])) => Task.Fut(Try(a, [Canceled, ..e]))

	## Run `body!` in a new scope. When it returns, its defers apply (last
	## first), and the children it spawned and the connections it opened that
	## still run are canceled and have ended. A reconnect loop opens one
	## scope per connection.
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

`all!`, `race!` and `timeout!` are Roc over `spawn!`, `scope!`, `await!` and the hosted `first!` (about 15
lines each, `.tmp/design/platform/Task.roc`). `Done(a)` is the scripted mode: children run in order on the
caller's stack, so the combinators work under `Io.scripted` with no host. A child's result crosses the
host as an erased thunk `Box({} -> a)`, never as `Box(a)` (the host could not drop an untaken `Box(a)`).
`spawn!` also boxes the child itself before it does anything else, so every child reaches the rest of
the code through one erased function type: that keeps `all!`/`race!` over lists of different closures,
nested in each other or in closures made by `List.map`, clear of a Roc compiler crash (Implementation
notes, "Compiler workarounds"). App code needs no workaround; it should call a list of closures with
`for` or `fold`, not `List.map` (a miscompile at `--opt=speed`, same section).

### 4.5 `pf.WebSocket`: roc-websocket on host-owned connections

```roc
## roc-websocket on the desktop platform. The host owns the wire: TCP, TLS,
## the opening handshake, frames, masking, Pong answers, keepalive Pings, the
## closing handshake, and a bounded inbound queue of whole messages, all on
## one IO thread per connection. A connection is a handle; every call returns
## it unchanged.
##
## A connection belongs to the **current scope** of the task that opened it
## (the task body, or the innermost `Task.scope!`), and closes (1001) when
## that scope ends. Recommended shape: one `Task.scope!` per connection,
## holding its `spawn!` helpers and its `defer!`. `receive!` and
## `receive_within!` wait, so they run in a task; the other calls never wait
## and also work in handlers, but prefer a socket task that sends what the
## model asks for (`Io.when!`) over a handle stored in the model: a stored
## handle goes stale when its owner ends.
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

	## The platform's tags. `Canceled`: the task that waited was canceled (a
	## message that arrives stays queued for the next `receive!`: nothing is lost).
	Errors : [Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)]
	Error : Ws.Error(WebSocket.Errors)

	## Everything this platform offers, as roc-websocket feature records.
	Ops : Ws.Core(WebSocket.Conn, WebSocket.Errors, Ws.ReceiveWithin(WebSocket.Conn, WebSocket.Errors,
		Ws.Ping(WebSocket.Conn, WebSocket.Errors, Ws.Pong(WebSocket.Conn, WebSocket.Errors,
		Ws.Buffered(WebSocket.Conn, WebSocket.Errors, {})))))
	ops : WebSocket.Ops

	## Open a connection, owned by the current scope of the running task.
	connect! : Io(s), Ws.ConnectRequest => Try(Ws.Opened(WebSocket.Conn), WebSocket.Error)

	## `Ws.Connect` for generic code.
	connector : Io(s) -> Ws.Connect(WebSocket.Conn, WebSocket.Errors, {})
}
```

Docs note for authors (F12 of round 3): after a resubscribe, a REST snapshot and live updates race in
any API; fill from a snapshot only where no live value arrived (the ticker's `fill`).

### 4.6 `core.Remote` and `load`

```roc
## The state of a value that loads: before the first load, while a load
## runs, its result, its error. `View.load` keeps one up to date.
Remote(a, e) := [Idle, Loading, Ready(a), Failed(e)].{
	## The value, if it is there.
	ready : Remote(a, e) -> Try(a, [NotReady])
}
```

### 4.7 `core.Ctx`: handlers start tasks

`Ctx(s)` keeps its reply effects (`request!`, `get!`, `post!`, `after!`, `now!`, `debounce!`, `digest!`,
`log!`, ...). Its fields are now three: `send! : Ctx.Send(s) => {}` with
`Send(s) : [Reply(Ctx.Effect, (Ctx.Payload -> Out.Reply(s))), Task((Await => Out.Reply(s)))]` (an effect
with its reply, or a direct-style task that gives its write at the end: the old `send_task!` field
merged in), `say!` unchanged, and `access! : List(U64), U32, Out.Reply(s) => s` (a task reads and writes
its part: apply the reply with mode 0 now, 1 at scope end, 2 not at all, and give the part; `env` is the
env of the task's block now). A platform runs an `Io` task as a `Task` whose `Await` answers the kinds
of `Io.of_task` (4.1); the block platform's `access!` crashes. Methods:

```roc
	## Start `task!` after this handler: it sees the handler's write. It is
	## owned by this handler's block and ends at the latest when the block goes.
	run! : Ctx(s), (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Start `task!` under `key`. The running task with the same key in this
	## key table (this item, or the top level) is canceled first: the latest
	## wins. Search as you type, autosave, a restartable timer. Tasks share
	## the table, so `io.latest!` and `ctx.latest!` with one key replace each other.
	## (It cancels the key now, and the new task takes the key first: kind 17.)
	latest! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}

	## Cancel the task with this key in this key table (this item, or the
	## top level), and drop the waiting `debounce!` with this key.
	cancel! : Ctx(s), Str => {}

	## The Ctx of a part at depth `d`, made from the Ctx of the whole with the
	## zoom of core `Lift` (`Ctx.Zoom`): replies and task writes are lifted
	## with `z.over`, task reads with `z.get`.
	zoom : Ctx(s), Ctx.Zoom(s, a), U64 -> Ctx(a)
```

On the desktop every reply effect of `Ctx` is implemented in Roc as a task (`platforms/desktop/main.roc`,
`ctx_for`): an HTTP reply is `Http.send!` then a write of the reply; `after!` is a sleep; `debounce!` is
a sleep under its key (so `ctx.cancel!` reaches it); a `Call` (`digest!`, `digest_file!`, `current_url!`)
is `io.op!` of its kind, but kind 6 answers an empty URL; `HttpFile` answers "no result" (browser-only). The experimental `Await` (`Ctx.spawn!`) runs as a task
over the same kinds. So the host has one async mechanism.

### 4.8 View nodes (`core.View`, re-exported by `Dvui`)

```roc
	## A task that runs while this node is mounted, as a subscription does. It
	## is canceled when the node goes: its `show`/`switch` part hides, its
	## `each` item is removed, its window closes.
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)

	## A task with a key from the model. When `key(model)` changes, the
	## running task is canceled and a new one starts with the new key: a
	## cancellation by data (search as you type, a reload round, a per-row check).
	task_of : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)

	## Keep the part behind `lens` loaded from `key(model)`: `Loading` when the
	## key changes, then `Ready` or `Failed`. A stale load is canceled, so it
	## never writes.
	load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)

	## An element with no HTML rule (no `tbody`): for frontends that are not HTML.
	node : Str, List(Attr(s)), List(View(s)) -> View(s)
```

`core.TestHost` gains `tasks : TestHost(s) -> List(Str)`: the task nodes mounted now, in document order,
as `"name key"`. `core.Lens` gains:

```roc
	## A lens to the `local` part of a `Shared` part: `io.focus(Lens.local({}))`
	## writes a component's own state without `{ ..p, local: { ..p.local, .. } }`.
	local : {} -> Lens(Lens.Shared(a, b), a)
```

### 4.9 `packages/dvui`: the `Dvui` vocabulary

Round 2's DVUI-reconciled vocabulary (`round2-ui.md` 9), with the structure combinators of `Html`, the
handlers with a `Ctx`, and the task nodes, reworked in batch 1 (`improve-B-style-widgets.md` 1 to 3 and 5,
`improve-C-effects-tooling.md` 2): typed props per widget kind, a `Style` record, typed colors and seed
themes. The package has five modules: `Dvui` (the vocabulary), `Prop` (the typed prop), `Style` (a
shareable look), `Color` and `Theme`. A widget is a node whose tag the host maps to a node kind once, when it
compiles the template; a prop is one or more core attributes, whose string value the host parses once
(static) or after each change (hole). Core's `Attr` and `View` and the `Html` package are unchanged.

**Typed props.** `Prop(s, w) := List(Attr(s))` has a phantom `w`, the widget kind. Each widget function
fixes it (`button : List(Prop(s, Dvui.Button)), List(View(s)) -> View(s)`), and a prop that only some
widgets take requires a capability method of `w` (`on_slide : (F64, s -> s) -> Prop(s, w) where
[w.accepts_slide : w -> {}]`). The markers are empty nominal types inside `Dvui` whose `accepts_*` methods
are never called. A prop on the wrong widget is a compile error that names the capability and the widget
(`tests/desktop/typing/`). The types are erased once, when the widget is built (`flat`): the wire output is
the same as untyped attributes, and no event or frame pays for them.

| Marker | Widgets | Capabilities |
|---|---|---|
| `Window` | `window` | paint, font, children, window |
| `Container` | `column`, `row`, `flow`, `stack`, `grid`, `scroll` | box, paint, children, click, hover, font |
| `Label` | `label` | box, paint, font, text_flow |
| `Button` | `button` | box, paint, click, font, focus |
| `TextInput` | `text_input` | box, paint, font, edit, submit, focus |
| `TextArea` | `text_area` | box, paint, font, edit, focus |
| `Checkbox` | `checkbox` | box, paint, font, check, focus |
| `Slider` | `slider` | box, paint, slide, focus |
| `Select` | `select` | box, paint, font, pick, focus |
| `Image` | `image`, `icon` | box, paint |
| `State` | the prop of `hover`, `pressed`, `focused`, `disabled` | paint |

| Capability | Props |
|---|---|
| box | `width`, `height` (and `_of`), `min_*`, `max_*`, `pad*`, `radius`, `shadow`, `opacity` |
| paint | `bg`, `fg` (and `_of`), `border`, `hover`, `pressed`, `focused`, `disabled` |
| children | `gap`, `align`, `justify`, `equal` |
| click | `on_click`, `on_click_with`, `on_click_run`, `on_click_latest`, `on_click_remove` |
| hover | `on_hover` |
| font | `font`, `font_size`, `weight`, `italic` |
| text_flow | `wrap`, `selectable` |
| edit | `value_of`, `placeholder`, `on_input`, `on_input_with`, `on_input_latest` |
| submit | `password`, `on_submit`, `on_submit_with`, `on_submit_run` |
| check / slide / pick | `checked_of`, `on_toggle` / `number_of`, `step`, `on_slide` / `selected_of`, `on_pick` |
| focus | `disabled_of`, `tab_index`, `no_tab`, `autofocus`, `on_focus`, `on_focus_with` |
| window | `title`, `title_of`, `size`, `min_size`, `font_face`, `theme`, `theme_of`, `on_close` |
| (none) | `id`, `class`, `class_of`, `tooltip`, `tooltip_of`, `align_self`, `anchor`, `on_with` |

`style` and `styled` need box and paint. Where aliases name a capability in an app helper's annotation:
`log_click : Str -> Prop(Model, w) where [w.Dvui.Clickable]` (also `w.Dvui.Styleable`). A prop **value** is
not shared across widget kinds (a non-function value cannot be polymorphic): `shared = Dvui.pad(8)` used on
a column and a button is a type mismatch; share a `Style`, or make it a function.

**Layout** (since "CSS layout default" in the implementation notes). Every window is laid out with CSS by
the host's Taffy port (`zig/taffy`, `host/layout.zig`); DVUI paints and handles input at the rects it gives.
The children props are CSS with fixed defaults, as if a user-agent sheet held them: `row`/`column` are
`display: flex` with `align-items: flex-start` (a button: `center` both ways), `flow` a wrapping flex row,
`grid`/`grid_cols` a grid (`repeat(n, minmax(0, 1fr))`, or the tracks `Px` px / `Fill` `minmax(0, 1fr)` /
`Fit` `auto` / `Pct` %; `justify-items: stretch` unless `justify(Center|End)`), `stack` a one-cell grid
with the anchors as self alignment. `gap`, `align`, `align_self` and `justify` are `gap`, `align-items`,
`align-self` and `justify-content`; `Px` sizes are the border box; `Fill` is `flex: 1 1 auto` on the main
axis and `align-self: stretch` on the cross axis; `equal` is `flex: 1 1 0` (min size 0) on every child. The
author's CSS overrides each property by the cascade (inline items ranked by position, M1). A box whose
`display` the author's CSS set (a stylesheet other than the UA sheet, or `style`), and the children of such a
box, use CSS's initial values instead: `align-items: normal`, so the items stretch as in a browser
(Tailwind's `flex`, `grid`). `Dvui.layout(Dvui)` / `BOINK_LAYOUT=dvui` keep DVUI's own box model (section 6's
walk) for one release: deprecated, then removed with its emulations (gap margins, justify spacers,
`gridCols`, `flowJustify`).

```roc
## packages/dvui/Prop.roc
Prop(s, w) := List(Attr(s)).{
	attrs : Prop(s, w) -> List(Attr(s))
	all : List(Prop(s, w)) -> Prop(s, w)                 ## a group of props as one
	plus : Prop(s, w), Prop(s, w) -> Prop(s, w)          ## also `+`
	static : Str, Str -> Prop(s, w)                      ## a raw prop (no capability: tests, escape hatch)
	quiet : Prop(s, w) -> Prop(s, w)                     ## `Attr.quiet` on each handler (mode bit 2)
	keeps_items : Prop(s, w) -> Prop(s, w)               ## `Attr.keeps_items` (mode bit 4)
	# chainable copies of the generic props, with the same capabilities:
	# id class tooltip width height min_/max_width/height pad pad_xy pad_each radius shadow opacity
	# gap align justify bg fg border font_size weight
	pad : Prop(s, w), U32 -> Prop(s, w) where [w.accepts_box : w -> {}]
	...
}

## packages/dvui/Style.roc: plain data, shareable between widget kinds, comparable
Style := { width : Style.Size ?? Fit, height ?? Fit, min_width, max_width, min_height, max_height : U32 ?? 0,
	pad : Style.Edges ?? Same(0), gap : U32 ?? 0, align : Style.Align ?? Auto, justify : Style.Justify ?? Start,
	bg : Color ?? Default, fg : Color ?? Default, border : U32 ?? 0, border_color : Color ?? Default,
	radius : U32 ?? 0, shadow : Style.Shadow ?? NoShadow, opacity : U8 ?? 100, font_size : U32 ?? 0,
	weight : Style.Weight ?? Inherit }.{
	Size : [Px(U32), Fill, Fit]
	Edges : [Same(U32), Xy(U32, U32), Each(U32, U32, U32, U32)]
	Align : [Auto, Start, Center, End, Stretch]
	Justify : [Start, Center, End, Between, Evenly]
	Shadow : [NoShadow, Drop(I32, I32, U32, Color)]
	Weight : [Inherit, Regular, Bold]
	Status : { hovered : Bool, pressed : Bool, focused : Bool, disabled : Bool }
	new : Style
	pad : Style, U32 -> Style                            ## one builder method per field
	...
	to_wire : Style -> List((Str, Str))                  ## fields that differ from the default
	sampled : (Style.Status -> Style) -> List((Str, Str))
}

## packages/dvui/Color.roc: `Dvui.bg(0x2864dc)` is a color (from_numeral)
Color := [Default, Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token(Color.Role)].{
	Role : [Surface, SurfaceSubtle, SurfaceInverse, Text, TextMuted, TextInverse, Border, Control, ControlText,
		Focus, Selection, Primary, PrimaryText, PrimaryWeak, PrimaryStrong, Success, SuccessText,
		Warning, WarningText, Danger, DangerText, Custom(Str)]
	hex : U32 -> Color
	alpha : Color, U8 -> Color
	mix : Color, Color, U8 -> Color
	to_wire : Color -> Str                               ## "#rrggbbaa", "@role" ("@x_name" for Custom), "" for Default
}

## packages/dvui/Theme.roc: six seeds, every role derived in Roc
Theme := { background : Color, text : Color, primary : Color, success : Color ?? 0x12664f,
	warning : Color ?? 0xb77e33, danger : Color ?? 0xc3423f,
	extra : List((Str, Color)) ?? [],                    ## app tokens: Token(Custom("chart"))
	overrides : List((Color.Role, Color)) ?? [] }.{      ## pin any derived role
	light : Theme
	dark : Theme
	roles : Theme -> List((Color.Role, Color))           ## the 21 roles, then the extras
	to_wire : Theme -> Str                               ## the `theme` prop: "surface=#..;text=#..;..."
}

Dvui :: [].{
	Window := [].{ accepts_window : Window -> {}, ... }  ## the markers (table above)
	...
	w.Clickable : where [w.accepts_click : w -> {}]
	w.Styleable : where [w.accepts_box : w -> {}, w.accepts_paint : w -> {}]

	Size : Style.Size
	Align : Style.Align
	Justify : Style.Justify
	Weight : Style.Weight
	Anchor : [TopLeft, Top, TopRight, Left, Center, Right, BottomLeft, Bottom, BottomRight]
	Wrap : [Clip, Ellipsis, Words]
	Axis : [Vertical, Horizontal, Both]
	KeyEvent : { key : Str, code : Str, ctrl : Bool, shift : Bool, alt : Bool, meta : Bool, repeat : Bool }

	# windows
	window : List(Prop(s, Dvui.Window)), List(View(s)) -> View(s)   ## first mounted = main window; others = child OS windows
	title : Str -> Prop(s, w) where [w.accepts_window : w -> {}]
	title_of : (s -> Str) -> Prop(s, w) where [w.accepts_window ..]
	size : U32, U32 -> Prop(s, w) where [w.accepts_window ..]      ## initial size, logical pixels
	min_size : U32, U32 -> Prop(s, w) where [w.accepts_window ..]
	font_face : Str, Str -> Prop(s, w) where [w.accepts_window ..]  ## family, file path
	theme : Theme -> Prop(s, w) where [w.accepts_window ..]
	theme_of : (s -> Theme) -> Prop(s, w) where [w.accepts_window ..]   ## a switch is one hole per window
	on_close : (s -> s) -> Prop(s, w) where [w.accepts_window ..]

	# containers
	column : List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)
	row, flow, stack : the same
	grid : U32, List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)   ## `cols` equal columns
	scroll : Dvui.Axis, List(Prop(s, Dvui.Container)), List(View(s)) -> View(s)   ## an `each` inside is virtualized
	spacer : {} -> View(s)
	separator : {} -> View(s)

	# layout (box; gap, align, justify, equal: children)
	width, height : Dvui.Size -> Prop(s, w) where [w.accepts_box ..]
	width_of, height_of : (s -> Dvui.Size) -> Prop(s, w) where [w.accepts_box ..]
	min_width, max_width, min_height, max_height, pad : U32 -> Prop(s, w) where [w.accepts_box ..]
	pad_xy : U32, U32 -> ..; pad_each : U32, U32, U32, U32 -> ..   ## left, top, right, bottom
	gap : U32 -> Prop(s, w) where [w.accepts_children ..]
	align, justify, equal ({})                            ## children
	align_self : Dvui.Align -> Prop(s, w)
	anchor : Dvui.Anchor -> Prop(s, w)

	# text
	text : Str -> View(s)
	text_of : (s -> Str) -> View(s)
	label : List(Prop(s, Dvui.Label)), List(View(s)) -> View(s)
	lines : (s -> List(Str)) -> View(s)                  ## one wrapping label, one hole
	font : Str -> ..; font_size : U32 -> ..; weight : Dvui.Weight -> ..; italic : {} -> ..   ## font
	wrap : Dvui.Wrap -> ..; selectable : {} -> ..        ## text_flow

	# inputs
	button : List(Prop(s, Dvui.Button)), List(View(s)) -> View(s)
	text_input : List(Prop(s, Dvui.TextInput)) -> View(s)
	text_area : List(Prop(s, Dvui.TextArea)) -> View(s)
	checkbox : List(Prop(s, Dvui.Checkbox)), List(View(s)) -> View(s)
	slider : F64, F64, List(Prop(s, Dvui.Slider)) -> View(s)
	select : List(Prop(s, Dvui.Select)), List(View(s)) -> View(s)
	option : Str, Str -> View(s)                          ## key, caption
	image : Str, List(Prop(s, Dvui.Image)) -> View(s)
	icon : Str, List(Prop(s, Dvui.Image)) -> View(s)     ## a name of DVUI's entypo set
	password ({}, submit), placeholder (edit), step (slide)
	radio_group : List(Prop(s, Dvui.Select)), List(View(s)) -> View(s)   ## `option`s; selected_of, on_pick
	progress : F64, List(Prop(s, Dvui.Progress)) -> View(s); progress_of : (s -> F64), ..   ## 0..1
	span : List(Prop(s, Dvui.Span)), List(View(s)) -> View(s)            ## in a label: color and font
	link : Str, (s -> s) -> View(s)                       ## in a label: clickable text

	# overlays and panes (batch 2A)
	dialog : List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)      ## modal; under `show`
	popover : List(Prop(s, Dvui.Overlay)), View(s), List(View(s)) -> View(s)   ## anchor, body;
	                                                      ## open_of: model-owned, else on hover
	context_menu : List(View(s)), View(s) -> View(s)      ## menu items, target (right click)
	menu_bar : List(View(s)) -> View(s); menu : Str, List(View(s)) -> View(s)
	menu_item : List(Prop(s, Dvui.MenuItem)), List(View(s)) -> View(s); accel : Str -> ..   ## menu
	tabs : List(Prop(s, Dvui.Tabs)), (s -> Str), (Str, s -> s), List({ key : Str, title : Str, content : View(s) }) -> View(s)
	split : Dvui.Axis, List(Prop(s, Dvui.Split)), View(s), View(s) -> View(s); ratio_of, on_split (split)
	expander : Str, List(Prop(s, Dvui.Overlay)), List(View(s)) -> View(s)
	open_of : (s -> Bool) -> ..; on_open : (Bool, s -> s) -> ..; on_dismiss : (s -> s) -> ..;
	placement : Dvui.Placement -> ..                      ## overlay
	value_of (kind 12, edit), number_of (12, slide), checked_of (13, check), selected_of (12, pick),
	disabled_of (13, focus)

	# look
	id, class, class_of, tooltip, tooltip_of : any widget
	bg, fg : Color -> Prop(s, w) where [w.accepts_paint ..]; bg_of, fg_of : (s -> Color) -> ..
	border : U32, Color -> ..                             ## paint
	radius : U32 -> ..; shadow : I32, I32, U32, Color -> ..; opacity : U8 -> ..   ## box
	hover, pressed, focused, disabled : Prop(s, Dvui.State) -> Prop(s, w) where [w.accepts_paint ..]
	                                                      ## bg, fg, border only: host state, no Roc call
	style : Style -> Prop(s, w) where [w.accepts_box .., w.accepts_paint ..]
	styled : (Style.Status -> Style) -> Prop(s, w) where [..same..]   ## sampled at build time
	tab_index : U16 -> ..; no_tab : {} -> ..; autofocus : {} -> ..   ## focus

	# events (the order to reach for: pure, task nodes, *_run/*_latest, *_with)
	on_click : (s -> s) -> Prop(s, w) where [w.accepts_click ..]
	on_click_with : (s, Ctx(s) => s) -> ..
	on_click_run : (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> ..       ## pending write, then the task
	on_click_latest : Str, (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> ..   ## the same under a key
	on_click_remove : {} -> ..
	on_input : (Str, s -> s) -> Prop(s, w) where [w.accepts_edit ..]
	on_input_with : (Str, s, Ctx(s) => s) -> ..
	on_input_latest : Str, (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> ..
	on_submit : (Str, s -> s) -> Prop(s, w) where [w.accepts_submit ..]
	on_submit_with : (Str, s, Ctx(s) => s) -> ..
	on_submit_run : (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> ..
	on_toggle (check), on_slide (slide), on_pick (pick), on_focus, on_focus_with (focus), on_hover (hover)
	on_with : Str, (Str, s, Ctx(s) => s) -> Prop(s, w)   ## any event, its data, a Ctx

	# structure (core Lift / View)
	each : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]   ## gated (Lift.each_eq)
	each_any : Lens(s, List(a)), (a -> Str), View(a) -> View(s)                             ## ungated
	focus : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]                   ## gated
	focus_any, focus_try, focus_with, focus_shared, each_sel, each_with, each_shared, show, switch   ## Dvui's; Html dropped focus_keyed, focus_with, focus_shared, each_shared in W6 (CHANGELOG)

	# tasks (core View)
	task : Str, (Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	task_of : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)
	load : (s -> Str), Lens(s, Remote(a, [Canceled, ..e])), (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)

	# subscriptions (in the window of their node)
	every : U64, (I64, s -> s) -> View(s)
	on_key_down : (Dvui.KeyEvent, s -> s) -> View(s)
	shortcut : List(Dvui.Mod), Dvui.Key, (s -> s) -> View(s)   ## shortcut([Ctrl, Shift], Z, redo); exact mods
	on_resize : (U32, U32, s -> s) -> View(s)
}
```

**Styles.** Three ways to give a look, all build-time only: list props or a chain (`Dvui.pad(16).gap(8).bg(Token(Surface))`);
a `Style` constant (`Dvui.style(card)`), the form to share between widget kinds; a status function
(`Dvui.styled(|st| Style.new.radius(6).bg(if st.hovered Token(PrimaryWeak) else Token(Primary)))`). `styled`
calls the function once per view build at five points (none, hovered, focused, hovered+pressed, disabled) and
writes the base props plus, per state, the props that differ from what the host shows below it, under the
state prefixes (`hover:`, `focused:`, `pressed:` against the hover sample, `disabled:`). The host composes
hover < focused < pressed < disabled; a state takes `bg`, `fg` and `border`. A state that only resets a
field writes nothing (the base stays). The look stays host state: no Roc call per frame or hover.

**Colors and themes.** A token is a typed `Color.Role` (`Token(Primary)`, `Token(Custom("chart"))`); a string
token is a compile error (`Token("primary")`), as is a misspelled role (with a "Maybe ... should be"
hint). A theme is six seeds; `Theme.roles` derives the 21 roles in Roc (mixes and a luma choice of the text
on each fill); the host gets the resolved `name=#rrggbbaa` table, so a theme switch is still one hole per
window and every token follows it with no hole of its own. The first window's well-known tokens (surface,
text, border, primary, control, control_text, danger, focus, selection) also restyle the built-in widgets.

**Handlers that start a task** (improve-C 2): `on_click_run(pending, task!)` writes `pending` at once, then
starts `task!` owned by the node's block (it sees the pending write, R4; it is canceled when the block
goes); `on_click_latest` and `on_input_latest` start it under a key (the previous one is canceled);
`on_submit_run` passes the text. They are `With` handlers: a `Ctx`-started task ends with an identity write.

**Write hints** are methods: `Dvui.on_input(|v, m| { ..m, draft: v }).quiet()`, `Dvui.on_submit(|_, m| add(m)).keeps_items()`
(core `Attr.quiet` / `keeps_items` on each handler of the prop). The `_at` and `_shape` handler variants are gone.

**Arguments.** `init!` gets the command-line arguments joined by newlines; `import pf.Args` gives
`Args.list`, `first_or(args, default)`, `get(args, i)` and `flag(args, "name")` (`--name=value` or
`--name value`).

Wire encoding (host parser contract): sizes `"120" | "fill" | "fit"`; colors `"#rrggbbaa" | "@token" | ""`
(`""`: none, a `Default` color, so a hole can go back to no color); `pad` one number or `"l t r b"`;
`anchor` `"gx gy"`; `weight` `"400" | "700"`; booleans present as `""`; state props prefix the name
(`hover:bg`, `disabled:fg`). Event data: `click` `""`, `input` the whole text (at most once
per frame per input), `submit` the text, `change` `"true"/"false"` | a decimal | an option key, `focus` and
`hover` `"true"/"false"`, `keydown` `key\tcode\tflags`, `resize` `w\th`, `close` `""`.

Not promised: CSS. No percent sizes, no weights other than 1, no flex-basis or shrink, no absolute position
except `stack`, no text shaping (no ligatures, complex scripts or bidi), fonts by family name only.

---

## 5. Semantics and rules

### 5.1 Ownership

| Started by | Owner | Key table | Ends when |
|---|---|---|---|
| `task(name, t)` in a view | its node (in the node's block: a `show`/`switch` part, an `each` item, a window, the root) | — | the block is freed |
| `task_of(key, t)`, `load` | its node and its current key | — | the block is freed, or `key(model)` changes (a new task starts with the new key) |
| `ctx.run!`, `ctx.latest!(key)` | the handler's block | the block's anchor | the block is freed; `latest!` or `cancel!` with the key |
| `io.run!`, `io.latest!(key)` | **the owner of the starting task's root** (its node and key, or its handler's block): a sibling, not a child | the root owner's anchor | as the owner; `latest!`/`cancel!` with the key, **from a task or a handler** |
| `Task.spawn!` | the current scope of the running task | — | that scope ends (body returns, `Task.scope!` returns); awaiting a child is how you keep it |
| `Task.all!`/`race!`/`timeout!` | a scope of the call | — | the call returns |
| `WebSocket.connect!` | the current scope of the running task | — | that scope ends (close 1001) |

The **anchor** of a block is its nearest enclosing `each` item block, or the root block. Envs change only at
`each` items, so a block and its anchor have the same env. Key tables belong to anchors: all handlers and
task nodes of one list item (or of the top level), whatever `show`/`switch` they sit in, share one table.
Nothing outlives its owner, and every running task is reachable from a mounted block.

### 5.2 The rules

| # | Rule |
|---|---|
| R1 | **One Roc thread.** Only one piece of Roc code runs at a time. A task's code between two waits is atomic with respect to handlers and other tasks: a `read!` then a `write!` with no wait between is a compare-and-set |
| R2 | **Waits** (cancellation points): `sleep!`, `yield!`, `send!`, `read_line!`, `when!`, `await!`, `all!`, `race!`, `timeout!`, the end of `scope!`, `WebSocket.connect!`, `receive!`, `receive_within!`. **Not waits**: `write!`, `defer!`, `read!`, `now!`, `print!`, `eprint!`, `exit!`, `run!`, `latest!`, `cancel!`, `spawn!`, `send!`, `close!`, `ping!`, `pong!`, `buffered_amount!`. Handlers never wait; `receive!` on the main stack crashes with "WebSocket.receive! waits: call it in a task" |
| R3 | **Writes apply at once**, in program order, to the one model box (in place), through the task's zoom with the env at the time of the write. The engine refreshes after each write as after a handler (holes, `show`, `switch`, `each`, `task_of` keys). A `read!` after a `write!` sees it. A write for a freed part is dropped |
| R4 | **Handler first.** A handler's write applies before any task it starts runs; the started task's first `read!` sees it |
| R5 | **Order.** Completions resume tasks in completion order (FIFO). Same-time completions are ordered by a seed in the simulation host (8.4) |
| R6 | **Cancel** marks the task and its descendants (its `spawn!` children and their children, its scopes' connections), bottom-up. Its current wait and every later wait give `Err(Canceled)` at once. Its `write!`, `print!`, `eprint!`, `run!`, `latest!`, `spawn!` and `connect!` are dropped; `read!` and `defer!` work. `io.run!`/`io.latest!` siblings are not descendants: they belong to the owner |
| R7 | **A write that makes its own task stale cancels it at that write** (its `task_of` key changes, its `show` hides, its item is removed): the task's later writes are dropped and its next wait gives `Canceled`. So `io.write!(|it| { ..it, status: Done })` as the last statement is always safe |
| R8 | **Defers** (`io.defer!`) apply when their scope ends, however it ends (return, cancel, crash of a task in the tree), last first, on the main stack. A defer is dropped only when the part it writes is gone: the host applies it through the env of the task block's anchor if that anchor is still mounted (a hidden `show` does not drop it; a removed item does) |
| R9 | **Stale reads.** `read!` in a task whose block was freed gives the part as it was when the block's anchor was freed: when an anchor with running tasks is freed, the host keeps a reference to the root model and the anchor's env of that moment until those tasks end. Never a crash |
| R10 | **`when!`** first yields (R13 budget; a cancellation point), then reads; while `f` gives `Err`, it parks until the next write to the model, then reads again. Level-triggered: it sees the model after a write, not every value in between. A loop whose write keeps its own condition true degrades to one turn per frame; the debug host names it |
| R11 | **Keys.** `latest!(key)` cancels the running task with that key in its key table (5.1), then starts the new one; `cancel!(key)` cancels it; `ctx.debounce!` uses the same table, so `ctx.cancel!` drops both |
| R12 | **Errors.** A task that ends `Err(Canceled)` is quiet. Another `Err` goes to standard error as `task failed [path]: <Str.inspect(err)>` (call kind 14); the path is the chain of names and keys (`chat socket > typing alice`). Errors a user should see are written into the model (as `load` does) |
| R13 | **Fairness.** Cooperative. Each loop turn resumes runnable fibers for at most 8 ms, then renders; the rest run next turn. `yield!` returns at once while the turn has budget, else after the frame. The debug host logs any single resume over 50 ms with the task path |
| R14 | **Crash.** `crash`, `roc_crashed`, or a stack overflow in a task abandons the task and its ancestors up to the root task of that tree (the one a node or a handler started); their scopes' children and connections are canceled and their defers apply; one log line with the path, the message and the live-allocation count. The app runs on. A crashed `task` node does not restart (it stays mounted and inert; the defers make the stale state visible). A crash in a handler, a hole or a defer (main stack), or a guard hit inside host code, is fatal |
| R15 | **Limits.** At most `max_tasks` live tasks (10,000; a refused start is a task canceled at once). Watchdog: a canceled task that waits 100 more times or runs 100 ms without ending is abandoned (its stack is reclaimed, its heap leaks, a line is logged) |
| R16 | **stdio.** `print!`/`eprint!` queue bytes for a writer thread; lines keep their order across tasks; the queue is unbounded with a warning above 16 MiB. A stale task never prints (R6) |
| R17 | **Exit.** Closing the main window without `on_close`, or `io.exit!(code)`: cancel every task, run the loop up to 2 s (defers apply, sockets close), flush stdout and stderr, exit with the code (0 for the window) |
| R18 | **Index lenses.** `Io.focus` with a lens to a list index is discouraged: after a removal it writes the wrong row. The `Io` of a task node inside `each` is the stable item `Io` |

### 5.3 Host operations (`Io.call!` kinds)

| Kind | Operation | Arguments | Answer | Waits |
|---|---|---|---|---|
| 0 | mode probe | — | status 0 (host); 7 in `Io.scripted` | no |
| 1 | HTTP request | `num` timeout ms (0 none); `text` `"METHOD URL\nname\tvalue\n..."` (a `boink-` name is a directive, never sent: `boink-max-bytes`, `boink-redirect`, `boink-credentials`, `boink-file`, `boink-init`; core `Http`, F3). `boink-file` is `ID`, the picked file as the body, or `ID\tSTART\tLEN`, at most `LEN` bytes of it from byte `START` (`Http.file_part_body`; a file that is gone is a network error, 0); `body` | status: the HTTP status, 0 network error (`text` the reason), 1 timeout, 2 canceled, 4 opaque (web: no-cors, a manual redirect); `text` response headers as `name\tvalue` lines, then `boink-url` the final URL; `body` | yes |
| 2 | sleep | `num` ms | 200, or 2 | yes |
| 3 | yield | — | 200, or 2 | yes (returns at once with budget) |
| 4 | random bytes (`io.random_bytes!`) | `num` the count, at most 65536 (a larger count: 6, no body) | 200 `body` the bytes of a secure random source | no |
| 5 | now | — | `num` ms since the epoch (an I64 as U64) | no |
| 6 | current URL (`Ctx.current_url!`) | — | 200 `text` path, query and fragment (web); `""` where there is no URL | no |
| 10 | read a line | — | 200 and `text`, 0 end of input, 2 | yes |
| 11 | print | `num` 1 stdout, 2 stderr; `text` | 200 | no |
| 12 | cancel a key | `text` key | 200 | no |
| 13 | park until the next model write (`when!`) | — | 200, or 2 | yes |
| 14 | task error | `text` the inspected error | 200 | no |
| 15 | exit | `num` code | 200 (the caller is then canceled) | no |
| 16 | digest | `text` `SHA-1`/`SHA-256`/`SHA-384`/`SHA-512`; `body` bytes | `body` the hash | no |
| 17 | take a key | `text` key; `num` 0, or 1 first wins | 200: the task with that key in the key table of the running task's owner is canceled, and the running task is entered under the key (`ctx.latest!`, `io.latest!`). With `num` 1 (`ctx.first!`, `io.first!`, F4): 7 when another live task holds the key (it keeps it; the caller ends without running), else 200 as above | no |
| 18 | monotonic clock (batch 3C, `Timer.monotonic!`) | — | `num` ms on `CLOCK_MONOTONIC` (the virtual clock in the simulation) | no |
| 19 | network probe (batch 3C) | — | 200 (`Io.restrict` without `net` answers 3: `WebSocket.connect!` asks it first) | no |
| 30 | read a file (`pf.File`) | `text` path, `num` max bytes (0: 256 MiB) | 200 and `body`; 4 not found, 5 denied, 6 other (`text`), 8 too large | yes |
| 31 | atomic write | `text` path, `body` | 200 (temp file, fsync, rename, directory fsync; a cancel before the rename keeps the old file) | yes |
| 32 | list a directory | `text` path | 200, `body` `KIND\tSIZE\tMTIME_MS\tNAME\n`..., sorted | yes |
| 33, 34 | open a watch; its next change | 33: `text` path → `num` id (owned by the innermost scope); 34: `num` id | 34: 200 `text` `c\|m\|r\tNAME`, `o\t` overflow; 3 gone | 34 |
| 35 | file chooser | `num` 0 open, 1 save, 2 directory; `text` `title\0default\0label\0exts...` | 200 path, 7 dismissed | yes |
| 36, 37, 38 | data directory; delete; make a directory | `text` path | 200 (36: `text` the directory) | 37, 38 |
| 40, 41 | clipboard text; set it (core `Clipboard`) | 41: `text` | 40: 200 `text`, 7 empty; 41: 200. Both: 2 canceled, 3 not on this host (`text` the reason), 5 denied | web yes; others no |
| 45, 46 | open in the default app; notify | `text` URL or path; `title\0body` | 200, `num` the program's exit code (macOS: 45 only, by NSWorkspace, `num` 0; 6 failed) | yes |
| 47 | environment variable | `text` name | 200 `text`, 7 not set | no |
| 50 | run a child to its end (`pf.Process`) | `text` `cwd\0program\0args...`, `body` stdin, `num` max output | 200, `num` exit code \| stdout length << 32, `body` stdout ++ stderr; 8 too large | yes |
| 51 | spawn a child | as 50 (no stdin) | 200, `num` id (owned by the innermost scope) | no |
| 52, 55 | its next stdout line; its exit | `num` id | 52: 200 `body`, 0 end; 55: 200 `num` code | yes |
| 53, 54, 56 | write its stdin; close it; SIGTERM | `num` id (53: `body`) | 200, 3 gone | no |
| 64 | cancel a child (`Fut.cancel!`, pf.Task; F4) | `num` the child's id | 200: the child and its descendants are canceled (R6); its siblings and the caller run on; nothing for an ended child | no |
| 65 | the root owner (`Ctx.root`, F4; from a handler) | — | 200: the next task this handler starts (`Host.start!`, web `roc_task`) is owned by the root block, and its keys are in the root's key table. It is canceled only at the exit; a write through its block after the block went is dropped (the web also cancels it at that write) | no |
| 66 | a quiet reply (`Cmd`, the `do` of `<boink:effect>`; from a handler, `say!` kind 15) | — | 200: the next reply this handler keeps (a timer; on DVUI and Blitz the task of a timer) writes nothing: when it is due the host drops it, with no call and no refresh (docs/EFFECT_DESIGN.md 6). The web answers it in the host, with no JavaScript call | no |
| 70 | storage get, text (`Ctx.load!` of a `Stored` with a text codec) | `num` 0 local, any other value session; `text` key | 200 `text` the value, 7 missing, 6 failed (`text` the reason) | no |
| 71, 72 | storage set, text (`store!`); remove (`forget!`) | `num` as 70; `text` key; 71: `body` the value (UTF-8) | 200; 8 the store is full (71); 6 failed (`text` the reason); 2 the task was canceled, nothing written | no |
| 73 | storage keys (`stored_keys!`) | `num` as 70 | 200, `body` the keys sorted, one per line; 6 failed | no |
| 74 | storage get, bytes (`load!` of a `Stored` with a binary codec) | `num` as 70; `text` key | 200 `body` the bytes (the stores keep them as base64 text); 7 missing; 6 failed or not base64 | no |
| 75 | storage set, bytes (`store!`) | `num` as 70; `text` key; `body` the bytes | 200; 8 the store is full; 6 failed; 2 the task was canceled, nothing written | no |
| 76 | clear an area (`clear_stored!`): the app's keys only | `num` as 70 | 200; 6 failed | no |
| 77 | durable storage (`durable_storage!`): ask the host not to evict the app's storage | | 200, `num` 1 granted, 0 refused; 6 failed | yes (web: `navigator.storage.persist()`) |
| 78 | exclusive take (`io.exclusive!`): wait for the lock `text` (web: Web Locks named under `storagePrefix`, add-on locks.js; native: a `flock` of `<data dir>/boink-locks/<name>.lock`, polled every 10 ms) | `text` name | 200, `num` the hold; 2 canceled; 6 failed (this task holds the name, no lock file, no add-on) | yes |
| 79 | exclusive release: end hold `num` (the host ends a hold with its task too) | `num` hold | 200; 4 no such hold | no |
| 80 | read a picked file (`Ctx.read_file!`, `read_file_range!`) | `num` the file id; `text` `""` the whole file, or `START\tLEN` | 200 `body`; 4 no such file (released, or a reload), 6 unreadable (`text`), 8 a whole read over 256 MiB (`num` the size) | yes (web; macOS: a file on disk is read on the IO pool) |
| 81 | digest of a picked file (`Ctx.digest_file!`, `digest_file_range!`) | `num` the file id; `text` `ALG` as 16, or `ALG\tSTART\tLEN` for at most `LEN` bytes from byte `START` | 200 `body` the hash; 4, 6 as 80; no size bound (a file is hashed in chunks) | as 80 |
| 82 | save (`Ctx.save_file!`, `save_copy!`) | `num` 0 saves `body`, a file id saves a copy of it; `text` the suggested name | 200 `text` where it went (web: always 200 and the name, a download), 7 dismissed, 4 no such file, 6 failed | yes (macOS: the save panel) |
| 83 | release a picked file (`Ctx.release_file!`) | `num` the file id | 200; 4 no such file | no |
| 84 | URL of a picked file (`Ctx.file_url!`) | `num` the file id | 200 `text` (web `blob:`, macOS `file://` and the path); 4 | no |
| 105 | open an HTTP transfer (core `Http.open!`, F10; `Io.restrict` group `net`) | as kind 1: `num` the timeout ms until the response head (0 none), `text` (a line `boink-stream\t1`: `Http.body_stream`, the body comes by 107 and 108), `body` | 200, `num` the transfer id, owned by the innermost scope; 0 network error (`text`), 2 canceled, 3 denied or not on this host (DVUI and macOS: `HTTP transfers (Http.open!): not on DVUI yet`, `... not on macOS yet`) | no (returns at once) |
| 106 | the next event of transfer `num` | `num` the id | 200 with `num` 1 sent (`text` `SENT\tTOTAL`, an empty total unknown), 2 the head (`text` the status, then `name\tvalue` lines and `boink-url`), 3 a chunk of the response body (`body`), 4 the end (again on each later read, also after 109); 0 network error (`text`, `BodyTooLarge` past `boink-max-bytes`), 1 timeout (no head in time), 2 canceled | yes |
| 107, 108 | write a chunk of a `body_stream` body (`body`); end that body | `num` the id | 200; 0 not a `body_stream` transfer, the body ended, the request over (`text`) | 107 on web (the stream's backpressure) |
| 109 | cancel transfer `num` (the request is aborted) | `num` the id | 200 | no |
| 120 | GPU open (`GpuDevice.open!`; docs/design/gpu-worker-design.md 6.5) | `text` `boink:core.GpuDevice.open!` (the mark `boink build` looks for; hosts ignore it) | 200 `num` the device, `text` the adapter; 3 no GPU path on this host (`text` says what); 6 no adapter | yes |
| 121 | compute pipeline (`Gpu.pipeline!`) | `num` the contract (1); `text` WGSL; `body` `ENTRY\nWORKGROUP\n` then `SLOT ACCESS STRIDE` lines (ACCESS `r`, `rw`, `s`). Cached by the whole `body` and the source | 200 `num` the pipeline (owner App); 9 the compiler's message or a layout mismatch | yes |
| 122, 123 | upload (`body` the bytes, `num` the usage bits (Indirect is 64), `text` the owner); buffer (`num` the size, `text` `USAGE\tOWNER`). Owner `task`, `app` or `surface ID` | | 200 `num` the buffer; 8 out of memory | yes |
| 124, 126 | write (`num` the buffer, `text` the offset, `body`); read (`num` the buffer, `text` `OFFSET\tLEN`) | | 200 (126: `body`); 9 out of range or a stale handle | yes |
| 125 | dispatch (`Gpu.dispatch!`, `dispatch_grid!`) | `num` the pipeline; `text` `ID,ID,...\tX[ Y Z]` | 200 when the GPU finished; 9 a stride or binding mismatch, a stale handle, too many workgroups in one dimension | yes |
| 127 | free any GPU handle | `num` the handle | 200 (a later use answers 9) | no |
| 128, 129, 130 | surface of `<canvas data-gpu=NAME>` (`text` NAME); resized (`num` the surface, `text` `W\tH` the size the app knows); frame (`num` the surface) | | 128, 129: 200 `num` the surface, `text` `W\tH` in device pixels; 130: 200 at the next display frame | yes |
| 131 | texture | `num` WIDTH * 2^32 + HEIGHT; `text` `FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\tDEPTH\tSAMPLES\tGENERATE` (tags by Roc name, every field present); `body` the levels, slices and tight rows of gpu-worker-design.md 6.4, or empty | 200 `num` the texture; 3 bytes in a depth format, a format and usage pair, a sample count or generated mips that WebGPU core does not give; 8; 9 | yes |
| 132 to 139 | GPU stage 2 (sampler, target surface, render) and kept free | | 3 in stage 1 | |
| 140, 141, 142 | Worker submit, wait, cancel (`core.Worker`, design 7.1) | 140: `text` `NAME\tTIMEOUT_MS\tON_CANCEL\tMEMORY_MIB\tMARK` (`MEMORY_MIB` 0: no limit; the web and Blitz do not read it), `body` the input; 141, 142: `num` the job id | 140: 200 `num` the job id; 141: 200 `body` the output, 2 canceled, 7 timeout, 11 lost (`text`); 142: 200. The web never answers 12 (refused) | 140, 142 no; 141 yes |
| 240 | platform `Worker.await!` (macOS, iOS, Android) | `num` the job id | 3 done (then `Host.work_take!`), 2 canceled, 7 timeout, 11 lost (`text`), 12 refused | yes |
| 241 | the tape of a game (core `Tape`) | `num` 0: this game (`take!`); 1: the game before a crash (`take_crashed!`) | 200 `body` the tape; 7 no tape; 3 no recorder (every host but the web) | yes |
| 143 | open an asset file (core `Asset.open!`, `of_bytes!`) | `num` 0: `text` `PATH\tMARK`; 1: `body` the bytes | 200 `num` the file, `text` its length; another status as in packages/core/Asset.roc | yes |
| 144 | read a slice (`Asset.bytes!`, `pixels!`) | `num` the file, `text` the slice | 200 `body`, for `pixels!` also `num` WIDTH * 2^32 + HEIGHT | yes |
| 145 | read a slice into the GPU (`Asset.upload!`) | `num` the file, `text` the slice and its target | 200 | yes |
| 146 | the files that changed, in `boink dev` (`Asset.changed!`) | | 200 `text` a path on each line | yes |
| 147 | close an asset file (`Asset.close!`) | `num` the file | 200 | no |
| 149 | text as pixels (core `TextRaster`) | `num` 1: a font (`font!`); 0: a sheet (`raster!`), `text` the request, `body` the texts | 200 `body` the sheet | yes |
| 150, 151 | Worker service open, close (`core.Worker.open!`, `close!`) | 150: `text` as 140 (the hosts read only `NAME` and `MEMORY_MIB`), `body` the start bytes; 151: `num` the port | 150: 200 `num` the port, 11 lost (`text`: the start failed or crashed, or no such name), 2 canceled; 151: 200 | 150 yes; 151 no |
| 152 | one message to a service and its answer (the test path, `tests/spec/service`) | `num` the port, `body` the message | 200 `body` the answer; 11 lost (`text`, the service crashed); 12 refused (closed or lost) | yes |
| 153 | open the sounds (core `Audio.open!`) | `text` the mark `boink:core.Audio.open!.media`, `body` the buses | 200 `num` the port; 3 not on this host | yes |
| 154 | load a clip (`Audio.load!`) | `num` the asset file, `text` the slice and the mode | 200 `num` the clip, `text` `NANOSECONDS\tCHANNELS`; another status as 143 | yes |
| 155, 156 | free a clip (`Audio.free!`); send commands (`Audio.send!`, `body`) | `num` the clip; the port | 200 | no |
| 157 | the names of the keys and buttons (`Controls.labels!`) | | 200 `text` a line for each; 3 | yes |
| 158 | facts of the machine (core `Facts`) | `text` the mark `boink:core.Facts` | 200 `text` a line for each; 3 | yes |
| 159 | saves (core `Saves`) | `num` 0 read, 1 write (`body`), 2 remove, 3 list; `text` `NAME\tMARK` | 200 `body` (read) or `text` (list); 3; 7 no such name; 8 no space | yes |
| 160 | open a capture stream (core `Media.open!`) | `text` `AUDIO\tCAMERA\tDEVICE`: `1` or `0`; `none`, `front`, `back`, `any`; a device id or empty | 200 `num` the stream id, `text` `WIDTH\tHEIGHT` (0 for audio only); 2 canceled; 3 not on this host (`text`); 4 no device; 5 denied; 6 failed (`text`). The stream is owned by the innermost scope: it stops when the task ends | yes |
| 161 | the next audio level | `num` the stream | 200 `text` the RMS level, 0 to 1, as a decimal (about every 50 ms); 2 canceled; 4 no such stream | yes |
| 162 | start a recording | `num` the stream; `text` a MIME hint or empty | 200 `num` the recording; 3 the format is not here; 4 no such stream | no |
| 163 | finish a recording | `num` the recording | 200 `num` a picked-file id, `text` `MIME\tMS\tSIZE`; 4; 6 failed | yes |
| 164 | close a stream | `num` the stream | 200; 4 | no |
| 165 | a photo from a stream | `num` the stream; `text` a MIME type (`image/jpeg`) | 200 `num` a picked-file id, `text` `MIME\t0\tSIZE`; 3 an audio stream; 4 | yes |
| 166 | waveform of a picked file (`Io.restrict` group `files`) | `num` the file id; `text` the bucket count | 200 `body` one byte for each bucket, the peak 0 to 255; 4; 6 not audio | yes |
| 167 | play a sound | `text` the URL | 200 when it ends; 2 canceled (the sound stops); 6 failed | yes |
| 168 | permission state (always allowed by `Io.restrict`) | `text` `microphone` or `camera` | 200 `text` `granted`, `denied`, `prompt` or `unknown` | web yes |
| 169 | devices | none | 200 `body` lines `KIND\tID\tLABEL`, KIND `mic`, `camera`, `speaker` | yes |
| 170 to 179 | kept for media | | 3 | |
| 180 to 188 | notification post, cancel, permission; reveal, Quick Look, open a handle; print the window, PDF of an element; announce (design 0010; `Io.restrict` group `desktop`) | | 3 until a host has the service | |
| 190 to 198 | folder pick, list, open in folder, write in folder, delete or make in folder, remember, recall, forget, make an app file (group `files`) | | 3 until a host has the service | |
| 200 | the region (core `Region.current!`, always allowed) | `text` `boink:core.Region` | 200 `text` the lines of `Region.of_text` (macOS, web); 3 not on this host | web yes |
| 210 to 213 | TCP connect, read, write, close (group `net`) | | macOS; 3 on the other hosts | |
| 220 to 226 | SQLite open, exec, query, next page, begin, end, close (group `files`) | | 3 until a host has the service | |
| 230 | JS effect call (core `Js.Call.ask!`) | `text` `boink:core.Js\tMODULE.NAME\nJSON`, the input as JSON | 200 `text` the answer JSON (empty reads as `{}`); 2 canceled; 3 not here (`text`); 4 a freed handle (`text`); 5 no module or export; 6 `text` the failure JSON (`fx.fail`); 7 `text` the thrown message; 9 `text` the answer has no JSON form | yes |
| 231 | free a JS handle (`Js.free!`) | `num` the handle | 200; 4 no such handle | no |
| 232 | start a JS stream (`Js.Events.listen!`) | `text` as 230 | 200 `num` the listener id, owned by the innermost scope. Errors as 230 | yes (until the JS function returns) |
| 233 | the next value of a stream (`next!`) | `num` the listener | 200 `text` the value JSON; 2 canceled; 4 no such listener (`text`); 6, 7, 9 as 230; 8 the stream ended | yes |
| 234 | stop a stream (`stop!`) | `num` the listener | 200; 4 | no |
| 235 to 239 | kept for JS effects | | 3 | |

Kinds 230 to 239 are JS effects (core `Js`, web only). `Io.restrict` passes them only when all six
groups of `Io.Allow` are true: JS can do anything. The mark `boink:core.Js` in the `text` of 230 and
232 is what `boink build` looks for. The template subscription `Sub("js", text, decode)` of
`<boink:listen>` has the same `text` as 232 (`Js.Events.sub_arg`; with arguments that have no JSON
form, no JSON follows the line break, and the runtime stops the stream with a `t` event). Its events
are `v\tJSON` a value, `f\tJSON` a failure, `t\tMESSAGE` a throw and `e\t` the end; after `f`, `t` or
`e` the runtime stops the stream (`Js.Events.read_event`).

Kinds 160 to 179 are in the `desktop` group of `Io.restrict`, but 166 (`files`) and 168 (always).
Core `Media` sends its mark `boink:core.Media` as the `body` of each media operation; a host ignores
it, and `boink build` finds it in the wasm. The `loadedmetadata` event of `<audio>` and `<video>`
gives `DURATION\tWIDTH\tHEIGHT` (`Media.info`). A media operation that a host does not have answers
3 with a reason; a host never stops the app on one.

GPU kinds 120 to 131 (statuses 2 canceled, 3, 6, 8, 9, 11 device lost) run on the web (`platforms/web/www/gpu.js`, an add-on that `boink build` puts in a site only for a wasm with the kind 120 mark), on the native hosts of `hostlib/gpu` (wgpu-native: Android and macOS) and on Blitz (`platforms/blitz/host/src/gpu_compute.rs`, the device of the window). DVUI and iOS answer 3 for kinds 120 to 131; macOS and Android answer 3 when the app has no GPU library. The web (`render.js`) and Blitz (`host/src/render.rs`) run kinds 132 to 135; every other host answers 3 for them, and every host for 138, 139 and 144 to 149. Kind 143 is the platform Worker of macOS, iOS and Android (it was kind 40, which is the clipboard kind). Kinds 136 and 137 (command lists and limits) and the frame loop of `main.game` run on the web (`game.js`), on Blitz (`host/src/game.rs`) and on the hosts of `hostlib/gpu`. Every host of 0.0.8 has the Worker (kinds 140 to 142). The web runs Worker services (kinds 150 to 152, `jobs.js`: a dedicated worker with one kept instance for each service), and macOS, iOS, Android, DVUI (`hostlib/jobs`) and Blitz (`host/src/jobs/services.rs`) run them on a thread for each service. Blitz and DVUI also send the `Post` records (0x0601) of a frame list to the services and gives their answers in `Frame.Raw.mail`. Kinds 127, 140, 142 and 151 do not wait (web: `NO_WAIT` in host.zig, the plain import `js_io`).

Kinds 70 to 73 and 80 to 84 (M11, M13) run on the web (runtime.js: `localStorage`, `sessionStorage`,
the `File` objects of an input's or a drop's event) and on macOS (hostlib/store.zig:
UserDefaults, the open panel and drops), on the desktop (`platforms/blitz/host/src/store.rs`: the local
area in `<data dir>/boink-storage.json`, written atomically on the IO pool at the end of a turn and at the
quit; the file chooser on its own thread, a drop from the OS on an enabled file input, which shows the
file's name; reads, digests and saves wait
on the IO pool, as kind 30) and on DVUI (hostlib/store.zig in `tasks.zig`: the local area in
`<data dir>/boink-storage.json`, written atomically on the job pool at the end of a turn and at the exit;
`Dvui.file_button`, a drop on an `on_picked` node; real reads, digests and saves on the job pool; ST1b). On the
web, 70 to 73 and 82 to 84 do not wait (`NO_WAIT_HI` in host.zig, the plain import `js_io`): no other task runs
between a task's `load!` and its `store!`. A canceled task's 71, 72 and 82 are dropped (status 2,
nothing written or saved). The web keys are under the mount option `storagePrefix` (default: the path of the
wasm URL and `:`, so the dev server's `boink-dev-keep` and the keys of another app on the origin are out of reach). A
picked file reaches the app as a handle in an event's payload: the refused count (past 64 live files),
then `ID\tSIZE\tMIME\tNAME` lines (`Ctx.picked`).

`Ctx.Effect` `Call(kind, num, text, bytes)` (step C0 of M11) sends one of these kinds from a handler
with a reply: the reply payload is the answer (`status`, `time` the number, `value` the text, `body`).

A `Ctx` task reaches these kinds through its `Await` (`Io.of_task`, 4.1): the platform's `Await.wait!`
answers kind 100 + k with `Host.call!` kind k, packing num and text into the body, and kind 99 with the
env of the block. Both are Roc code in `platforms/desktop/main.roc` (`await_for`); only kind 17 is new
host work.

WebSocket operations go through `Host.ws!(kind, conn, num, bytes)`:

| Kind | Operation | Arguments | Answer |
|---|---|---|---|
| 20 | connect (waits) | `num` max message bytes; `bytes` `"url\nprotocols,csv\nname\tvalue..."` | 200, `num` the connection id, `text` the protocol |
| 21, 22 | send text, binary | `conn`, `bytes` | 200 |
| 23 | receive (waits) | `conn` | 200, `num` 1 text (`text`) or 2 binary (`body`) |
| 24 | receive within `num` ms (waits) | `conn`, `num` | as 23, or 7 timed out |
| 25 | close | `num` code, `bytes` reason | 200 |
| 26, 27 | ping, pong | `bytes` payload | 200 |
| 28 | buffered amount | `conn` | 200, `num` queued bytes |

Error statuses for every WebSocket kind: 2 canceled, 3 closed (`num` code, `text` reason, `body` `[clean, by]`
with by 0 peer, 1 us, 2 transport), 4 closing, 5 refused (`text`), 6 too large (`num`), 8 invalid close
(`text`), 9 control frame too long (`num`), anything else network (`text`).

### 5.4 Patterns (the docs lead with the first row)

| Pattern | How |
|---|---|
| **Per-item work** (a queue, uploads, per-field checks) | A task inside the `each` item, under `show(status == Running, task(..))` or `task_of(\|item\| item.value, ..)`. The item's status is the program: cancel, retry and remove are writes, and the tasks follow by data (`uploads.roc`, `checks.roc`) |
| Bounded concurrency | A `when!` loop that promotes `Queued` to `Running` while `count_if(Running) < n` (`slots!`, 5 lines) |
| A long-lived task that follows the model | `when!` in a loop, diffing against a local `var` (the ticker's `sync!`) |
| Ordered fan-out over a stream | The sliding window (D8): spawn while the window has room, print the oldest when it is full or the input is done, one loop whose condition includes the drain (`while $more or !$flight.is_empty()`, `lines.roc`) |
| Fan-out, each shown as it arrives, then a total | `Task.all!` whose children write their part and return `Ok` on failure (`dashboard.roc`) |
| Race with a timeout | `Task.timeout!(io, ms, child!)`; `Task.race!` for mirrors |
| A socket for the life of a screen | A `task` node with a reconnect loop; one `Task.scope!` per connection holding its helpers (`spawn!`) and its `defer!` (`chat.roc`, `ticker.roc`) |
| Debounce | `ctx.latest!(key, \|io\| { io.sleep!(ms)?; ... })`, or `task_of`/`load` keyed by the input (`search.roc`) |
| Restartable timer | `io.latest!("typing ${user}", ...)` |
| Retry with backoff | A loop with `io.sleep!($backoff)?` |
| Cancel from the UI | Change a status or a `task_of` key, hide the node, or `ctx.cancel!(key)` |
| "Running" state that must not go stale | `io.defer!` resets it however the scope ends |
| Long computation | `io.yield!()?` in the loop |
| Tool mode | A `task` node that reads stdin, writes stdout, and ends with `io.exit!(0)` |

`Err(Canceled) => return Err(Canceled)` arms are optional: swallowing `Canceled` by accident is harmless
(the next wait gives it again, and writes are dropped).

---

## 6. Host architecture (Zig, `platforms/desktop/host/`)

### 6.1 Threads

| Thread | Owns and runs | Touches Roc memory |
|---|---|---|
| UI (main) | SDL3 and DVUI, the retained tree, the engine, the one model box, all Roc code, the task table, the timer heap, every fiber stack | Yes. The job threads (below) run Roc code too, on their own memory only |
| HTTP pool (`std.Io.Threaded`, `concurrent_limit` 64, 1 MiB thread stacks) | DNS, connect, TLS, one HTTP exchange each (`std.http.Client`, shared, keep-alive); file reads for `image`; above the limit ops queue in the host | No: host buffers only |
| One IO thread per WebSocket | DNS, TCP, TLS, upgrade, frames, Pong answers, keepalive, closing handshake, the inbound queue (6.8) | No |
| stdin reader, stdout/stderr writer | Lines in (blocking read); queued bytes out (a blocked pipe never stalls the UI) | No |
| Job threads (`core.Worker`, kinds 140 to 142; `hostlib/jobs`, DVUI, macOS, iOS, Android, Blitz) | The pool of job threads, each with its own job fiber and stack. A job runs the app's `roc_job` on a copy of its input and gives back its answer as a host buffer | Yes, only the job's own memory: its copied input, its allocations and its answer. No UI state, no task, no tree |
| GPU thread (`hostlib/gpu/gpu.zig`, Android and macOS) | The wgpu-native calls of kinds 120 to 131, and the answers | No: copies of the bytes of each call and of its answer |

A job thread runs a pure Roc function. It touches no UI state. A job that a timeout or a cancel stops keeps its Roc allocations: they are not freed, and the host does not count them (GPU8). A job that crashes or overflows its stack loses only that job. On the web a job has its own wasm instance, so its memory goes with the instance (GPU3).
The GPU thread holds no Roc memory: a call of kinds 120 to 131 is copied to it, and its answer is copied back (GPU13).

### 6.2 The completion queue and the waker

A completion is `{ task_id, op_seq, status, num, text: []u8, body: []u8 }` in host memory, pushed onto a
lock-free MPSC stack (Treiber); the producer then calls the **waker**. The UI thread swaps the stack out and
reverses it (FIFO). On resume it copies `text`/`body` into a Roc `Str`/`List(U8)` (one memcpy) and frees the
host buffer. A completion whose `op_seq` no longer matches the task's current wait (canceled and moved on)
is dropped. Waker per mode: window, `dvui.refresh(win, @src(), null)` (thread-safe, pushes an SDL event);
headless test and simulation, an `eventfd` the loop polls.

### 6.3 The frame turn

```
loop:
  1. wait   timeout = 0 if runnable fibers or tree_dirty; else min(win.waitTime(), next timer, next watchdog)
            backend.waitEventTimeout(timeout)                      # SDL events or a waker event
  2. drain  completions (FIFO) and due timers -> their tasks runnable
  3. resume runnable fibers in FIFO order until each waits or ends,
            8 ms budget (R13). Each write: apply (R3) -> engine refresh -> Sink -> tree writes;
            freed blocks cancel their tasks (R7), changed task_of keys restart, parked when! become runnable
  4. frame  win.begin(); backend.addAllEvents(&win); walk the main window, then each child window (6.11)
            -- pure: reads cells, writes only host-only node state (hover, focus, composing, measured)
  5. dispatch the queued widget events in walk order (6.10); each handler runs on the main stack;
            its write refreshes; tasks it starts become runnable (R4); task nodes mounted by the
            refresh have their starters called; key subscriptions and shortcuts
  6. win.end(); if 3 or 5 changed the tree, dvui.refresh(null) so the next turn waits 0
```

Rules: Roc never runs during step 4; fibers resume only in step 3, outside the frame, so each walk sees all
writes; handler results show in the next frame (one extra frame, back to back). Shutdown and `exit!` follow
R17. A host flag `BOINK_TASKS_ON_MAIN=1` runs each task to completion on the main stack, one at a time (no
concurrency), for debuggers and sanitizers.

### 6.4 Fibers and stacks

| Item | Choice (verified in the round-3 spike) |
|---|---|
| Switch | `std.Io.fiber.contextSwitch`, always through one `noinline fn switchTo(from, to)` (LLVM kept a pointer in `rsi` across an inlined switch); a naked entry trampoline. 26 ns per resume+yield pair |
| Stack | `mmap(8 MiB + 256 KiB, PROT_NONE, MAP_PRIVATE \| MAP_ANONYMOUS \| MAP_NORESERVE)`, then `mprotect` the top 8 MiB read-write; the bottom 256 KiB is the guard. Lazily committed: about 72 to 82 KB RSS per parked task of 300 Roc frames. Platform option `BOINK_TASK_STACK_MB` |
| Pool | Up to 64 free stacks; `madvise(MADV_DONTNEED)` on release above the first 64 KiB |
| Probes | Both Roc backends probe every frame over 4 KiB (LLVM unrolled or a loop; the dev backend a loop). Zig compiler_rt in the app archive (`__modei5`, 16 KiB frames) and glibc are not probed: the guard stays 256 KiB |
| Canary (required) | At entry of `roc_alloc`, `roc_realloc` and **every hosted function**: if `sp < guard_top + 64 KiB` on a fiber, abandon the task (R14) before touching any host state. Without it, a recursion that allocates hits the guard inside `malloc` every time (5 of 5 runs) |
| `in_host` flag | Set around host code that runs on a fiber (allocator, hosted functions). A guard hit while it is set is fatal |
| SIGSEGV | `sigaction(SIGSEGV, SA_SIGINFO \| SA_ONSTACK)` with a 64 KiB `sigaltstack` on the UI thread. Fault in the running fiber's guard and `in_host` clear: rewrite the saved context (`RIP` to `abandonTrampoline`, `RSP` to a static 64 KiB abandon stack) and **return**; the trampoline marks the task crashed, wakes its joiners, drops its spawn closure and switches to the scheduler. The dead stack is never resumed. Any other fault: restore `SIG_DFL` and return (the process dies with a core). `ucontext_t` is declared by hand (Zig 0.17's std has none) |
| `roc_crashed` | A plain C call on the current stack: on a fiber, abandon the task (the same path); on the main stack, fatal. Log the path and the live-allocation count (an abandoned task's heap leaks: acceptable on a bug path) |
| Windows (later) | `CreateFiber`/`SwitchToFiber`; the Roc API does not change |

### 6.5 Task table and scheduler (`sched.zig`)

```zig
const Task = struct {
    id: u32, gen: u32, fiber: *Fiber,
    owner: Owner,                 // .node = { block, node, key_gen } | .handler = block
    block: BlockId,               // whose env and model the root Io reads (io_for(block))
    anchor: BlockId,              // key table and defer target (5.1)
    root: TaskId,                 // the root of this tree (for R14 and run!/latest! ownership)
    scope: ScopeId,               // innermost open scope
    key: ?[]const u8,             // in the anchor's key table
    state: enum { runnable, waiting, done, canceled, crashed, abandoned },
    wait: Wait,                   // timer, op (op_seq), join, first, park_write, scope_close, stdin
    result: ?RocErasedCallable,   // the spawn result thunk (take! increfs, scope end decrefs)
    canceled_waits: u8, cancel_ns: u64, // watchdog (R15)
    path: []const u8,             // "chat socket > typing alice"
};
const Scope = struct { id: u32, task: TaskId, parent: ?ScopeId,
    children: List(TaskId), conns: List(ConnId), defers: List(Defer) };
const Defer = struct { block: BlockId, write: RocErasedCallable }; // applied last first at scope end
const KeyTable = std.StringHashMap(TaskId);  // per anchor block, also holds debounce keys
```

- `Host.start!(block, key, box)`: in a starter call (6.10), owner = that node; from a handler, owner = the
  handler's block; from a task, owner = the running task's `root.owner` (R6, D2). Key "" means none.
- `Host.spawn!(box)`: a child of the running task's current scope; `join!`, `take!`, `first!` as 4.4;
  `scope_open!`/`scope_close!` push and pop scopes; `scope_close!` applies defers, cancels the scope's
  children and connections, and waits for the children (bounded by R6 and R15).
- Block free (engine callback): cancel the tasks whose owner block is freed; if the block is an anchor with
  running tasks, keep `(root model ref, env)` for R9 until they end; drop the anchor's key table.
- After each write (R3): if a task's own block or key went stale in that refresh, mark it canceled (R7);
  move every task parked on kind 13 to runnable.
- Timers: a min-heap on the UI thread (sleep, `receive_within!`, watchdog, `every` subscriptions).
- `model!(block)` returns the root model with one more reference; `env!(block)` the block's current env
  (the frozen pair after R9).
- `write!(block, mode, box)`: mode 0 applies now unless the running task is canceled; mode 1 appends a
  `Defer` to the running task's current scope. Applying calls the box with `{ model, env }` and stores
  the returned box as the model, as replies do today.

### 6.6 Hosted functions (the ABI)

`platforms/desktop/main.roc` declares (`platforms/desktop/Host.roc` documents each):

| C symbol | Roc | Purpose |
|---|---|---|
| `roc_call` | `call! : U32, U64, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }` | 5.3 |
| `roc_write` | `write! : U32, U32, Box(({ model : Box(m), env : List(U64) } -> Box(m))) => {}` | block, mode, write |
| `roc_model` | `model! : U32 => Box(m)` | the root model now (incref) |
| `roc_env` | `env! : U32 => List(U64)` | the block's env now |
| `roc_start` | `start! : U32, Str, Box(({} => {})) => {}` | 6.5 |
| `roc_cancel_key` | `cancel_key! : U32, Str => {}` | R11 |
| `roc_spawn` | `spawn! : Box(({} => Box(({} -> a)))) => U64` | child, result as a thunk |
| `roc_join` | `join! : U64 => U16` | 3 done, 2 canceled |
| `roc_take` | `take! : U64 => Box(({} -> a))` | incref'd thunk |
| `roc_first` | `first! : List(U64) => U64` | index of the first to end |
| `roc_scope_open`, `roc_scope_close` | `scope_open! : {} => U64`, `scope_close! : U64 => {}` | 4.4 |
| `roc_ws` | `ws! : U32, U64, U64, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }` | 5.3 |

Provided to the host: `roc_init` (`Str => Box(Model)`, the command-line arguments joined by newlines),
`roc_view` (`{} -> Template(Model)`), `roc_render` (`Box(Model) -> Str`, the render law; `""` in a release
flavor), and the drop helpers `roc_drop_str`, `roc_drop_keys`, `roc_drop_model`, `roc_drop_hole` (as the
block platform). The host defines `roc_alloc`, `roc_realloc`, `roc_dealloc` (glibc `malloc` family behind
the canary; a live counter in debug builds), `roc_dbg`, `roc_expect_failed`, `roc_crashed`. The 64-bit glue
(`platforms/desktop/host/roc_platform_abi.zig`) is generated with
`roc glue <roc checkout at a520eed>/src/glue/src/ZigGlue.roc <out> platforms/desktop/main.roc` and
committed; regenerate it after every nightly bump. A `RocStr` is 24 bytes; boxed functions are called with
`callErased` (the same ABI as the wasm host) and dropped with `decrefErasedCallable`.

### 6.7 HTTP

`std.http.Client` (one, shared, keep-alive pool) on `std.Io.Threaded` with `concurrent_limit` 64. The UI
thread copies the request (method, URL, headers, body) into host memory and submits it as an `Io` future;
the worker writes the response into host buffers and posts a completion. Cancel (R6) cancels the future
(`Io.Threaded` interrupts the blocking syscall); the connection is not returned to the pool. The HTTP
client keeps its default small write buffer (1 KiB), so the TLS `flush` bug (6.9) does not apply.

### 6.8 WebSocket IO threads (`net/ws.zig`)

One thread per connection owns the socket and the TLS client (verified: 20,000 messages, 0 bad, 195 MB/s,
TSan 0 warnings; the two-thread design races and breaks on KeyUpdate):

1. Connect on the IO thread: DNS, TCP (`TCP_NODELAY`: without it a round trip took about 7 ms), TLS for
   `wss://` (std handshake + `tls-records`, 6.9), the RFC 6455 upgrade (16 random key bytes, `Sec-WebSocket-Protocol`,
   extra headers), check `101` and `Sec-WebSocket-Accept` (`std.crypto` SHA-1, base64). Post the connect
   completion.
2. Loop: `poll` the socket for IN (and for OUT while the write queue is non-empty) and an `eventfd`.
   - **Write at most one frame per turn, only on POLLOUT** (blocking writes of the whole queue deadlock
     against a peer that is also writing).
   - **Read once per POLLIN, then decrypt every complete record already buffered** (check the 5-byte record
     header against the buffered bytes): `readIndirect` decrypts one record per call.
   - Frames: about 300 lines from roc-websocket's `Frame` and `Protocol` rules: fragments, control frames
     inside fragments, 1002 on protocol errors, 1009 over `max_message`, 1007 on invalid UTF-8.
   - Pongs answered at once; a Ping after 30 s of silence; no Pong within 30 s closes with 1006
     (`Closed({ by: Transport, .. })`).
   - Inbound queue of whole messages, bounded (1,024 messages or 16 MiB): at the limit the thread stops
     reading and TCP flow control pushes back. A `receive!` posts its wait; a message wakes it through a
     completion; a canceled `receive!` leaves the message queued.
3. UI-thread `send!`/`close!`/`ping!`/`pong!` encode, append to the mutex-protected write queue and write
   the eventfd; they never wait. `buffered_amount!` is the queue size.
4. Scope end or app exit: queue Close 1001, finish the closing handshake within 5 s, close the socket, end
   the thread. Later calls on the handle give `Closed`.

Plain `ws://` uses the same loop without TLS.

### 6.9 TLS: the `tls-records` package

`wss://` uses **`tls-records`**, a standalone Zig package in this repo at `zig/tls-records/` (a path
dependency in the root `build.zig.zon`, never fetched; its own `build.zig`, `README.md` and UPL-1.0
license, so it can move to its own repository by copying the directory). It is not a copy of std:
std's `std.crypto.tls.Client.init` does the handshake, the certificate chain check, host verification
and SNI; `tls_records.split(&client)` then takes the negotiated keys out of the client's public fields
and returns a sans-IO `Decryptor` and `Encryptor`. The std record layer is never used. Evaluation and
alternatives: `docs/gpu/tls-options.md` (option B).

The host's `transport.RecordsTls` (`platforms/desktop/host/transport.zig`) runs the handshake blocking
through the connection's `Blocker` (deadline, abort), with its socket buffers on the IO thread's stack,
then decrypts every complete record after each socket read and encrypts each chunk the loop writes.
What the package fixes, compared with Zig 0.17's `tls.Client` (unchanged in 0.17.1 and master,
2026-11-19):

- A TLS 1.3 KeyUpdate(update_requested) is answered: the transport queues KeyUpdate(update_not_requested)
  sealed with the **old** key and switches the write key after it, at once, even with no data to send
  (`wantWrite()` turns true). std rotates the write key on read and never answers, so the peer fails our
  next record with `bad_record_mac` (verified with `openssl s_server`, command `K`).
- No data loss on writes: `encrypt` reports how much it consumed (std's `flush` drops buffered plaintext
  beyond one output slice). The old rule "the TLS `write_buffer` holds at most one record" is gone; the
  WebSocket loop hands the transport chunks of up to 64 KiB.
- The halves share no mutable state (std's `eof` copies the client by value: a TSan race).
- TLS 1.2 renegotiation requests (HelloRequest) are ignored; any other post-handshake handshake message
  is an error, never application data. NewSessionTicket is skipped, even across records.
- A decrypt error sends the matching fatal alert; `deinit` sends close_notify (best effort).

Limits, all from std's handshake: no ALPN, TLS 1.2 only with ECDHE_RSA suites (a TLS-1.2-only ECDSA
server fails), no client certificates or resumption, blocking handshake. HTTPS keeps `std.http.Client`
(1 KiB write buffer: the `flush` bug does not apply), so one handshake implementation serves both.

Fragility: the package reads public but undocumented `Client` fields (`application_cipher`, `read_seq`,
`write_seq`, `input`, ...). A rename is a compile error; a change in their meaning fails the first record
with `bad_record_mac` (AEAD), never wrong plaintext. Tests: its unit tests run in `desktop-test-net`;
`zig build wire` in `zig/tls-records` (echo over TLS 1.2 and 1.3, KeyUpdate `K`/`k` and renegotiation
against `openssl s_server`, about 25 s) is the check to run on every Zig upgrade. The std bugs are drafted
for upstream in `tls-options.md` Appendix A.

### 6.10 The tree, the walk and the dispatch

The engine is the block host's engine, shared by both hosts in `hostlib/engine/` (`engine.zig`,
`compile.zig`, `keyed.zig`, `lis.zig`; phase 18, implementation notes "Phase 18 (part 3): shared
engine"). The desktop instantiates it for 64-bit with its output going to a `TreeSink` instead of the
DOM op stream, and its templates compiled to node prototypes instead of HTML.

| Sink call | Tree |
|---|---|
| `template(ti, protos)` | keep node prototypes: kind (from the tag, once), parent index, static style (parsed once), static text. A slot or a text hole is an `anchor` proto (zero size, skipped by the walk) |
| `clone(ti, base, before)` | copy the protos into the node pool, link them before `before` |
| `text(h, bytes)` | the node's text cell |
| `prop(h, kind, name, bytes)` | parse by name through a comptime table (`name -> field, parser`); `hover:`/`pressed:`/`focused:` go to state props; kind 12 sets `value_dirty` |
| `on(h, event, block, handler)` | the node's handler span |
| `move(first, last, before)`, `remove(first, last)` | O(1) splice of a sibling range (doubly linked) |
| `sub`/`unsub` | timers (`every`), key filters, window events |
| `sub` of kind `"task"` | a task node (skipped by the walk); mounting its block calls its handler, which starts the task; freeing the block cancels it; a `task_of` key change is a `switch` replacing the block (3.1) |

`Node` and `Style` are `round2-ui.md` 4 (kind, `gen`, links, `tag`, `style`, `text`, `edit` buffer,
flags `value_dirty`/`checked`/`disabled`/`hovered`/`focused`/`composing`/`mounted_now`, `number`,
`scroll_info`, handlers, `measured`). DVUI ids are `hash(parent id, @src(), id_extra)` with one call site per
kind and `id_extra = gen << 32 | index`: an item moved by keyed reconcile keeps its caret and focus; a
reused slot gets fresh widget state.

Walk (`walk.zig`): one DVUI call per node kind (`round2-ui.md` 3.1 and 5.1). Since "CSS layout default"
every container is a plain `BoxWidget` whose children get `Options.rect` from the Taffy layout (`place.zig`;
4.9 "Layout"); what follows is the deprecated DVUI layout (`BOINK_LAYOUT=dvui`): `BoxWidget` for
`column`/`row` (gap as a leading margin on each child after the first, all other margins 0; `align` as
cross-axis gravity or cross `expand`; `justify` by expanding spacers; `Px` sizes as border-box min = max
content), `FlexBoxWidget` for `flow`, `OverlayWidget` for `stack`, rows of `equal_space` boxes for `grid`,
`ScrollAreaWidget` with the node's `ScrollInfo`, `labelNoFmt`/`TextLayoutWidget` for text, `ButtonWidget`
driven by hand (children inside), `TextEntryWidget` on the node's buffer, `dvui.checkbox`/`slider`/
`dropdown` on a copy of the cell, `dvui.image` from a host cache, `dvui.icon` from the entypo table, tooltips
after the widget. DVUI has no disabled state: the host grays, drops `tab_index`, and drops results.

Dispatch (`dispatch.zig`): widget results become `(node, block, handler, event, data)` records in walk
order (data in the frame arena); after the walk each runs through `engine.dispatch` if its block is still
live; at most one `input` per text input per frame. Pointer events do not bubble: the innermost widget wins
(a container checks `dvui.clicked` after its children). Keys go to the focused widget, then to the
window's `shortcut` and `on_key_down` subscriptions; Tab and Shift-Tab move focus. Hover and focus are host
state; a Roc call happens only for `on_hover`/`on_focus`.

### 6.11 Text entry sync (controlled inputs without caret jumps)

| Rule | Why |
|---|---|
| The entry's text is the node's `edit` buffer (host memory), passed to DVUI as `.array_list` | It survives culling, `show`, a frame where DVUI did not see the widget, and keyed moves |
| The `value` hole (kind 12) is a separate cell; a write sets `value_dirty` | The engine writes only when the cell changed, so a model that echoes the input writes nothing |
| Between `init` and `processEvents`: if `value_dirty` and `value != edit`, splice: keep the common prefix `p` and suffix `s`, replace the middle (selection `[p, len - s]`, `textTyped(middle)`), map the old caret and selection (an index `<= p` stays, `>= len - s` shifts by the change, inside goes to the end of the replacement); then `scroll_to_cursor_next_frame = false`, `text_changed = false` | A model that rewrites part of the text (upper-casing, a formatter) keeps the caret where the user types; no echo `input` (verified headless) |
| `input` once per frame with the whole buffer, after the walk | Several keys in one frame are one write |
| IME: while composing (the last text event for the entry was `selected` and the selection is not empty) no `input` and no splice; the commit sends one `input` | The model never sees preedit text (unverified: needs a manual ibus/fcitx test) |

### 6.12 Culling (virtualized `each` in a `scroll`)

An `each` slot that is the content of a `scroll` (directly, or the only child of its column or row) is
walked only for visible items: per item a `measured` main-axis size kept in the node, a lazily rebuilt
prefix sum, the running mean for unmeasured items (50 walked on the first frame), binary search of the
viewport (`ScrollInfo`) plus one item of overscan each side, and leading and trailing spacers. A changed
measurement anchors the first visible item (shift `viewport.y`) and refreshes. **Culling never unmounts**:
culled items keep their blocks, cells, subscriptions and task nodes. DVUI frees per-id state of unseen
widgets, so all semantic state (text, checked, outer scroll, focus by node) lives in the host. Measured:
about 1 ms per frame at 10k rows, 3.2 ms at 100k (the slot length removes the remaining O(n)).

### 6.13 Windows

The first mounted `window` node is the main SDL window (`SDLBackend.initWindow`). Every other mounted
`window` node (found anywhere, hoisted, walked after the main tree) is a child OS window
(`dvui.osWindow(.., .{ .open_flag = &node.open, .id_extra = handle })`), open while mounted; the host raises
DVUI's limit of 5. Title per frame (main window: the backend's `title` only when the cell changed); size is
the initial size only; `persist_window_geometry = false`. Close: with `on_close`, dispatch `close` and let
the model decide; main window without it, exit (R17); child window without it, stays open and the check
host reports it. Each window has its own `dvui.Theme` built from its `theme` tokens (`surface`, `text`,
`border`, `primary`, `control`, `control_text`, `danger`, `focus`, `selection`); `font_face` loads a file
once with `dvui.addFont`. Wayland decorations: the compositor's (xdg-decoration) where it offers them, else
the host draws a title bar and frame in DVUI (`decor.zig`); libdecor only when asked for (Implementation
notes, "Desktop: Wayland decorations").

### 6.14 Checks (debug builds)

The render law after each refresh (canonical dump of the tree, as `View.render`; host-only state is not in
it), unique keys, quiet and shape promise checks (the keyed-scope disjointness check went with the keyed scope in C1) (all ported from the block
host); new lines for unknown tags, prop names and unparsable values; the 50 ms resume warning; the
`when!` busy-loop detector (a task that parks less than once per turn for 10 turns); live allocations at
exit. The model capture check of the wasm host needs allocator headers and comes last.

---

## 7. The roc-websocket adapter

roc-websocket says: "A platform that hands out whole messages implements `Ws.Core` directly and uses none of
the pure core." The desktop platform is such a platform, so the adapter is **built in**: the platform module
`WebSocket` (4.5), no separate repository.

| roc-websocket feature record | `WebSocket` field | Host |
|---|---|---|
| `Ws.Core(c, e, r)` (`send!`, `receive!`, `close!`) | `ops.send!`, `ops.receive!`, `ops.close!` | kinds 21/22, 23, 25 |
| `Ws.ReceiveWithin` | `receive_within!` | 24 (a timer on the UI thread races the message) |
| `Ws.Ping`, `Ws.Pong` | `ping!`, `pong!` | 26, 27 (automatic Pongs are the IO thread's job; these are for apps) |
| `Ws.Buffered` | `buffered_amount!` | 28 |
| `Ws.Connect` | `connector(io)` | 20 |
| `Ws.Bytes`, `Ws.Random` (byte streams) | not offered in v1 | later: `Net.connect!` so `Client.open!` runs here too |

- Package: roc-websocket 0.0.7, unmodified (round 2 verified it compiles with the project nightly; the
  "fix" of round 1 B was an artifact of the old MCP checker). The platform header uses its release URL
  (`https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst`);
  apps that name `Ws.*` types add the same URL.
- Generic roc-websocket code (`Ws.drive!`, `Ws.messages`, `Ws.close_and_wait!`, any function over
  `Ws.Core(c, e, r)`) runs on these connections unchanged (the chat app checks `WebSocket.ops` against a
  generic echo).
- Error mapping: `Ws.Error(WebSocket.Errors)`; `Closed({ code, reason, clean, by })` from status 3, `Closing`
  from 4, the platform tags from the rest (5.3).
- Differential test (later): with byte streams, roc-websocket's Roc `Client` is the oracle for the Zig
  framing against the same scripted server.

---

## 8. Testing strategy

Every driver has a step limit and a wall-clock limit, and every command runs under the memory cap of
`BRIEF.md`. No stress tests.

### 8.1 Levels

| Level | Tool | Covers | Where |
|---|---|---|---|
| Task logic, no host | `Io.scripted(model, script)` in any Roc program: HTTP from a table, instant sleeps, `read!` of a fixed model, `when!` gives `Canceled` unless true at once, combinators in order | Parsing, error paths, which URLs, retry decisions | `roc build` + run of `tests/desktop/scripted/*.roc` (the `tasktest`/`whentest` programs of section 12 are the first two) |
| View plus tasks, no host | `TestHost`: `fire_on`, `write`, `lawful`, `evals`, and `tasks` (which task nodes a model runs, with keys) | Task nodes follow the model (search key, reload round, row status) | `roc test` in `packages/core`, `packages/dvui`, `tests/unit/desktop/` |
| Dvui views | `TestHost` with `Dvui` views (the round-2 Counter, Todos, Form probes) | Vocabulary, hole counts per event | `packages/dvui` and `tests/unit/desktop/` |
| Fiber layer | Zig unit tests plus the spike's test platform (modes 1 to 7) | Resume from several call sites in one function (Debug and ReleaseSafe); generic `spawn!`/`take!` at several types; 10,000 children; `crash` in a fiber; guard hits with small and large frames, canary on and off (mode 5); 0 live allocations | `platforms/desktop/host/test/`, `tests/desktop/fiberpf/` |
| Headless UI | The real host with DVUI's **`testing` backend** (no window, no GPU): `dvui.testing.moveTo(tag)`, `click`, `writeText`, `pressKey`, `settle` against widgets addressed by `Dvui.id`; the render law after every step | Walk, dispatch, text sync, props, rect goldens after `settle`, culling | `zig build desktop-test` |
| Races and timing | **Simulation host**: the headless host with a virtual clock and a scripted world instead of the I/O threads (6.2 waker = eventfd) | R1 to R18, debounce, stale cancel, reconnect backoff, typing timers, watchdog, crash propagation, unmount ownership, backpressure | `zig build desktop-sim` |
| Wire | Local Python servers (8.3) against the real I/O threads | HTTP(S), WebSocket framing, handshake, keepalive, TLS, KeyUpdate | `zig build desktop-net` |
| Real window | `SDL_VIDEO_DRIVER=x11` run of an example with a scripted input file (the `proto_main.zig` way: `win.addEvent*`); idle CPU over 5 s | Loop, waker, frame pacing, 0 % idle | manual and `zig build desktop-window` |
| Release smoke | Real HTTPS and a public echo WebSocket | CA bundle, real timers | manual |

### 8.2 Scripts

One script language for the headless and the simulation host (`tests/desktop/scripts/<app>.txt`):

```
# world (simulation only)
route GET /eu 200 "12" after 120ms
route GET /us 503 "" after 40ms
ws wss://chat.test/ws/chat at 300ms send "bob\thi"
stdin "a\nb\n" eof
# driver
click #reload
type #query "roc"            # DVUI writeText into the widget with this id
key enter
advance 250ms                # virtual clock (simulation); real wait capped (headless)
expect text #total "total: 12 visits"
expect tasks [" 1", "stdin "] # TestHost.tasks format
expect sent wss://chat.test/ws/chat "typing\tme"
expect stdout "200 http://a.test/1"
expect law                    # render law now
```

The simulation host orders same-time completions by a seed; each script runs with seeds 1 to 20, so an
ordering bug reports a seed to replay. A golden trace of task events (start, wait, write, cancel, defer,
end, with paths) is compared per script.

### 8.3 Local servers (`tests/desktop/servers/`, all started by the test step on a free port, killed at the end)

| Server | Source | Use |
|---|---|---|
| `http_server.py` | new: `http.server` + `ssl`, routes from a JSON file (status, body, delay, echo of method and body), plain and TLS | HTTP(S) apps (dashboard, search, uploads, checks, lines) with `BOINK_CA_FILE` |
| `echo_server.py`, `ping_server.py`, `ping_client.py` | copied from `roc-basic-cli-websocket/tests/` | Echo, close from either side, 70,000-byte messages, a Ping every second while Roc is busy |
| `tls_echo_server.py` + `cert.pem`, `key.pem` | from the round-3 spike (`.tmp/design/ref/tls/`) | `wss://` and the duplex test (20,000 messages) |
| `openssl s_server` | system `openssl`, driven by `keyupdate.sh` (spike) | KeyUpdate(update_requested): the next client write must succeed |

### 8.4 What each test must prove (exit evidence)

- The TSan build of the WebSocket IO-thread code (`-Ddesktop-tsan`) reports 0 warnings on the duplex test.
- A canceled `receive!` loses no message (cancel during a burst, then receive all, count them).
- A Ping sent while Roc is busy in a 2 s computation is answered within 100 ms.
- Three connections plus five HTTP requests at once all complete; the UI frame time stays under 16 ms.
- Idle CPU over 5 s with an open socket and no traffic: 0 frames, 0 wakes beyond keepalive.

---

## 9. Build integration

### 9.1 Dependencies: fetched and pinned

A new root `build.zig.zon` holds one **lazy** dependency:

```zig
.dependencies = .{
    .dvui = .{
        .url = "git+https://github.com/david-vanderson/dvui#9fa2a3f1f24f1c65a90864d9fca76c85c200d685",
        .hash = "<written by zig fetch>",
        .lazy = true,
    },
},
```

Created once with `tools/zig/zig fetch --save=dvui git+https://github.com/david-vanderson/dvui#9fa2a3f1f24f1c65a90864d9fca76c85c200d685`
(the commit evaluated in rounds 1 to 3, 2026-11-18; README: "Tested with Zig v0.17.0"). DVUI's own
`build.zig.zon` pins SDL3 (`allyourcodebase/SDL#c487899…`, SDL 3.4.18), FreeType
(`david-vanderson/freetype#4938878…`) and svg2tvg by content hash; Zig fetches them into the global cache
(`~/.cache/zig/p`) the first time a desktop step is configured. Offline machines run
`zig build --fetch=all -Ddesktop` once. SDL3 and FreeType build from source: the executable needs only
`libc`, `libm`, `libpthread`, `libdl`; SDL `dlopen`s X11, Wayland, GL and Vulkan at run time. Updating DVUI
is a deliberate change: new `zig fetch`, then `desktop-test` (the walk touches `BoxWidget`, `ButtonWidget`
and `TextEntryWidget` fields).

Web-only builds never fetch DVUI: the desktop steps call `b.lazyDependency("dvui", ...)` only when
`-Ddesktop` is passed (default false); without it they fail with "pass -Ddesktop".

Two DVUI instances: `.backend = .sdl3` (module `dvui_sdl3`, backend module `sdl3`) for the app, and
`.backend = .testing` (module `dvui_testing`) for headless and simulation tests; both with
`.@"tree-sitter" = false` and `.@"tiny-file-dialogs" = false`, accesskit off.

### 9.2 Linking (path A, verified end to end)

```
roc build --target=x64glibc --opt=<speed|size|dev> --output=<cache>/app.a examples/desktop/<app>.roc
zig: executable = platforms/desktop/host/main.zig (+ dvui_sdl3, sdl3) + app.a, target x86_64-linux-gnu, libc
```

The platform target is `x64glibc: { inputs: [app], output: Archive }`: the archive holds the app and the
Roc builtins and needs only `roc_alloc`, `roc_realloc`, `roc_dealloc`, `roc_dbg`, `roc_expect_failed`,
`roc_crashed` and the hosted functions. Spike: `roc build` 1.7 s, cold `zig build -Doptimize=ReleaseSafe
-j6` 76 s, binary 35 MB with debug info. Debug app builds may use `--opt dev` (0.5 s; also probed).
Path B (a prebuilt `libhost.a` so `roc build` alone makes the executable) is the release phase.

### 9.3 Steps and options (`build.zig`)

The step names as `build.zig` has them (refreshed in batch 3A; the design round's `desktop-apps`,
`desktop-sim`, `desktop-net` and `desktop-window` became the steps below). `scripts/ci.sh` runs them.

| Step | Does |
|---|---|
| `desktop-check` | `tests/desktop/check.sh`: `roc check` of every `examples/desktop/*.roc` and `*/app.roc`, `roc test` of `packages/dvui`, `tests/unit/desktop`, the platform and the examples with expects, the typed-prop cases of `tests/desktop/typing`, every example built at `--opt=speed` |
| `desktop-smoke` | No DVUI: build `examples/desktop/counter.roc`, link a host that calls `roc_init` and `roc_view` and prints the op list; compare with the expected list |
| `desktop-test-fiber` | Fibers, guard, canary and the generic spawn ABI: unit tests and the fiber test platform |
| `desktop-test-net` | Completion queue, HTTP(S), WebSockets, stdio: unit tests and wire tests against local servers (`python3`, `openssl`); `-Ddesktop-tsan` adds the TSan wire build |
| `desktop-test-engine` | No DVUI: the shared engine's unit tests (`hostlib/engine/`), the tree sink, the render law, scripted events (`tests/desktop/scripts/<app>.txt`) at `--opt=speed` and `dev` |
| `desktop-test-sched` | The scheduler in the simulation host: `tests/desktop/sched/<app>.txt` against `<app>.expected` at seed 0, the same steps at seeds 1 to 20; the `--boink-test` runner tests |
| `desktop-test-real` | The real host (wall clock, HTTP pool, stdio threads) against the local servers (`tests/desktop/real/run.sh`) |
| `desktop-hello` | DVUI on its testing backend: two frames and a click (`-Ddesktop`) |
| `desktop-test-dvui` | The DVUI walk and dispatch on the testing backend: the scripts, rect and style goldens (`-Ddesktop`) |
| `desktop-test` | Build `-Dapp` and run its test script `-Dscript` with `--boink-test` (flags after `--`); the window host with `-Ddesktop`, else headless |
| `desktop-test-window` | Apps in SDL windows under X11 (and Wayland) with scripted input files (`-Ddesktop`, needs `DISPLAY`) |
| `desktop-run` | Build one app with the window host and run it: `-Dapp=examples/desktop/todos.roc [-- args]` (`-Ddesktop`) |
| `test`, `e2e-web`, `release` | Web side: roc expects, Zig unit tests and node harnesses; the browser suite; the release bundles. Must stay green after every core change. **Size table** for core changes: every web example at `--opt=size` (`scripts/roc-build-app.sh` flags), before and after |

Options: `-Ddesktop` (fetch and build DVUI), `-Dopt=speed|size|dev` (Roc, web apps), `-Ddesktop-optimize`
(Zig host: debug, safe, fast, small; default safe), `-Ddesktop-tsan`, `-Dapp`, `-Dscript`, `-Dfreetype`.
Every step: `TMPDIR=<repo>/.tmp/tmp`, run under `systemd-run --user --scope --quiet -p MemoryMax=16G
-p MemorySwapMax=0 timeout 600`.

---

## 10. Example apps (`examples/desktop/`)

Each network app takes its base URLs from the `init!` flags (default the public example host), so the
tests point it at the local servers.

| App | Shows | Origin (checked in 12) |
|---|---|---|
| `counter.roc` | The smallest app; `desktop-smoke` | round 1 |
| `todos.roc` | `each`, `scroll` (culling), seed themes, a `Style` constant and `styled` rows, `.quiet()`, `.keeps_items()` | round 1 |
| `signup.roc` | Slider, select, checkbox, `disabled_of`, a `styled` button with a `disabled:` look, `on_click_run` + an `Io` task | round 1 Form |
| `dashboard.roc` | Five fetches at once, each panel as it arrives, then the total (`Task.all!`, `timeout!`, `task_of` reload round) | round 2 (a) |
| `chat.roc` | Two permanent websockets with backoff, HTTP history, typing timers (`io.latest!`), heartbeat in a per-connection scope, generic roc-websocket code | round 2 (b) |
| `search.roc` | Debounced search: `load` keyed by the query, and `on_input_latest` + `ctx.cancel!` | round 2 (c) |
| `stdio.roc` | stdin lines into the model and upper-cased to stdout while the window stays live | round 2 |
| `ticker.roc` | Three exchanges, a socket per row, `sync!` with `when!`, `defer!` badge, snapshot `fill` | round 3 (a) |
| `uploads.roc` | Row-style queue, `slots!` with `when!`, `defer!`, cancel all, retry, remove | round 3 (b) |
| `checks.roc` | Per-field server checks as row tasks (`show` + `task_of`), submit waits with `when!` | round 3 (c) form |
| `lines.roc` | Tool mode: stdin URLs, sliding window of 8 requests in order, `exit!` | round 3 (d) |

---

## 11. Resolved conflicts

| # | Conflict | Sources | Decision |
|---|---|---|---|
| 1 | GPU library | round 1 candidates | DVUI + SDL3, host-owned retained tree walked each frame (manager) |
| 2 | Platform and frontend names | `platforms/gpu` (rounds 1, 2), `packages/gpu` (round 1 libraries) | **`platforms/desktop`** (it is a desktop platform; GPU is DVUI's business) and **`packages/dvui`** |
| 3 | WebSocket threads | round 2: reader thread + pool writer drain + mutex | **One IO thread per connection** (spike: the two-thread design races in `tls.Client.eof` and breaks on KeyUpdate) |
| 4 | TLS client | std as is; a vendored, patched `tls/Client.zig` (rejected by the user) | **`tls-records`** (`zig/tls-records`, a standalone package): std's handshake, our record layer for WebSockets (answers KeyUpdate, no `flush` data loss, no one-record write limit); HTTP keeps std (6.9) |
| 5 | Allocator canary | round 2: "turns most overflows graceful" | **Required** at `roc_alloc`, `roc_realloc` and every hosted entry, plus the `in_host` fatal rule |
| 6 | Generic result ABI | `Box(a)` or thunk | **Thunk only** (`Box({} -> a)`); `Box(a)` results leak when nobody takes them |
| 7 | `io.run!`/`io.latest!` scope | round 2: children of the current scope, canceled when the body returns; keys invisible to `ctx.cancel!` | **Owner-scoped siblings** sharing the owner's key table with handlers (D2); `Task.spawn!` stays the structured child |
| 8 | Key table granularity | round 2: per block (a `show` inside an item made a separate table) | **Per anchor** (nearest `each` item, or the top level) |
| 9 | Writes after cancel | round 2: all dropped; round 3: cleanup needed | Dropped, except **`io.defer!`** (D3); defers apply even when the task's own `show` block is gone, as long as its item exists (needed for the ticker badge) |
| 10 | `await!` shape | round 2: nested `Try`, `Fut.cancel!` | **Flat `await!`**, no `Fut.cancel!`, no hosted `cancel!` (D5) |
| 11 | WebSocket lifetime | round 2: the task that opened it | **The current scope** (D6); handles in the model are the second choice |
| 12 | Waiting for the model | polling with `sleep!` | **`io.when!`** (D1), parked on call kind 13, woken after every write |
| 13 | `when!` true at once in a loop | round 3 D7.4 wanted a budget, the round-3 stub returned without any host call (a freeze) | `when!` **yields first** (kind 3), then reads |
| 14 | Self-staling write | unspecified | Canceled **at that write** (R7, D7.1) |
| 15 | `read!` after the block is gone | round 2 "works"; round 3 "the part as it was" | The host keeps the root model reference and the anchor's env from the moment the anchor was freed (R9) |
| 16 | `print!` after cancel | unspecified | Dropped (D7.6) |
| 17 | Crash of a `task` node | restart or not | **No restart**; defers make the state visible (D7.5) |
| 18 | Tool mode exit | open | **`io.exit!`** (D9); a windowless mode stays out of scope |
| 19 | `Lens.local` (D10) | include if trivial | **Included** (4 lines); `with_shared`'s parameter renamed (shadowing warning) |
| 20 | Upload progress (D11) | — | Later |
| 21 | C2 `Effect.Call` | round 1: proposed; round 2: superseded for tasks | **Dropped**. New operations are `Io.call!` kinds; on the desktop every `Ctx` reply effect is a task in Roc (4.7) |
| 22 | Where `Template` lives | platform | **Core** (C1); no new op (phase 3 follow-up) |
| 23 | Task node in the IR | round 2: `Task(Out.Text(s), (Str, Io(s) => {}))` (a new function type to lift) | ~~`Task(Str, Out.Text(s), Attr(s))`~~ superseded in the phase 3 follow-up: a **`Sub` of kind `"task"`** (and a `Switch` for `task_of`); the starter is an `On ... With` handler, lifted by the existing `lift_attr` (3.1) |
| 24 | `Io` fields | round 2: `write! : (s -> s)`, `model! : {} => s`; round 3: `write!` with a mode | **Env-carrying** `write! : U32, (s, List(U64) -> s)` and `model! : {} => (s, List(U64))`, so moved items keep their writes; a task's `Io` built by `Io.of_task` from its `Ctx` (phase 3 follow-up) |
| 25 | How `Ctx` builds an item's `Io` | round 2: "as `Ctx.zoom` lifts replies" | Phase 3 follow-up: `Ctx.zoom(ctx, z, d)` takes the `Lift` zoom and lifts one `access!` closure; the `Io` is built at task start (`Io.of_task`), not per part (3.1) |
| 26 | Frame turn order | round 2 concurrency (input, handlers, then fibers) vs round 2 UI (fibers before the frame) | 6.3: completions and fibers **before** the walk, handlers **after** the walk; handler-started tasks run at the next turn's step 3 (wait 0), which still satisfies R4 |
| 27 | Engine refresh per write vs per turn | round 2: "frames coalesce per turn" | Refresh after **each** write (as a handler; R7 needs it); frames coalesce per turn. Coalescing refreshes is a later optimization |
| 28 | Headless testing | round 1: no library (`-Dgpu-headless`); round 2 UI: DVUI testing backend | **DVUI testing backend** for headless and simulation hosts |
| 29 | Stack size | A 16 MiB, B 1 MiB | **8 MiB + 256 KiB guard**, lazily committed (spike) |
| 30 | Where blocking I/O runs | A: Uring; B: Threaded | **`std.Io.Threaded`** for HTTP (Uring has no connect or DNS); dedicated threads for WebSockets and stdio |
| 31 | App widget vocabulary | rounds 2-3 stand-ins (`Dvui.col`, `Dvui.button(label, h)`, `Dvui.input`, `Dvui.field`, `Dvui.lines`, `Dvui(s)`) | The real `Dvui` (4.9) and `View(s)`; `lines` is an app helper; the blur check is `on_focus`; `on_*_with` handlers added |
| 32 | Task error output | round 3 stub: `eprint!` from Roc | Call kind 14, so the host adds the task path and the debug overlay counts it |
| 33 | DVUI fetch | path dependency in spikes | Root `build.zig.zon`, lazy, URL + hash, gated by `-Ddesktop` (9.1) |
| 34 | Web `Ctx` tasks | — | ~~The block platform's `access!` (a top-level function) crashes with "this platform does not run Io tasks yet"; the runtime throws on a `"task"` subscription; JSPI tasks are the WASM phase~~ **Done** (phase 18, part "Html task handlers"): `access!` is the hosted `Host.access!`, `Io.call!` kinds run in the runtime over JSPI, `"task"` subscriptions start task nodes; `Html` has `on_click_run`, `on_click_latest`, `on_input_latest`, `on_submit_run`, `task`, `task_of`, `load`. `pf.Task`, WebSocket and engine extraction remain |
| 35 | `Remote` while reloading | open | `Loading` drops the old value; decide `Reloading(a)` after the first real app |

---

## 12. Verification of this document

All runs used `tools/roc/roc` (nightly-2026-11-18-a520eed) with `--no-cache`, under
`systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`, `TMPDIR` in the
worktree. Stubs (gitignored) are in `.tmp/design/` of the worktree; `.tmp/design/README.txt` lists them and
`.tmp/design/check.sh` runs the capped check.

| What | Files | Result |
|---|---|---|
| Changed core: the real `packages/core` plus C1, C3, C6, C7 | `core/` | `roc check`: no errors; `roc test`: 20 expects pass (including `TestHost.tasks` and the moved `Template` expects) |
| `packages/dvui` | `dvui/Dvui.roc` | check clean; 17 expects pass |
| Round-2 Dvui probes (Counter, Todos, Form) on the changed core | `uitests/` | 25 expects pass |
| Desktop platform Roc side | `platform/main.roc`, `Host.roc`, `Task.roc`, `WebSocket.roc` | check clean |
| **The 8 apps of rounds 2-3 on the final API** | `apps/r2_dashboard.roc`, `r2_chat.roc`, `r2_search.roc`, `r2_stdio.roc`, `ticker.roc`, `uploads.roc`, `form.roc`, `lines.roc` | all 8: no errors, no warnings |
| `Io.scripted` programs, built and run | `core/tasktest.roc`, `core/whentest.roc` | `Ok(["roc-lang", "roc-ray"]) \| Err(HttpErr(Network("no script entry"))) \| Err(Status(503)) \| read: roc` and `Ok(3) \| Err(Canceled)` |
| Web side on the changed core | `html/`, `blockpf/` (block platform with `core.Template` and `start!`), `webapps/` (`todomvc`, `fetch`, `tasks`, `await`, `promises`, `subs`) | all check clean |
| Not verified here | sizes of the web apps with C6; any Zig code of this design beyond the spike and prototype | phases 1, 3 and later |

---
## 13. Implementation plan

Rules for every phase: work in the worktree; all commands capped (`BRIEF.md`); `TMPDIR` in the worktree;
no commits (the manager commits after each phase). A phase that touches `packages/core`,
`packages/html` or `platforms/web` also ends with `zig build test`, `zig build e2e-web` and the size
table (9.3). The `.tmp/design/` stubs are the starting point for every Roc file below.

| Phase | Name | Depends on |
|---|---|---|
| 0 | DVUI pin and a headless frame | — |
| 1 | C1: `Template` into core | — |
| 2 | C3, C4, C7: `View.node`, docs, `Lens.local` | 1 |
| 3 | C6: core tasks (`Io`, `Remote`, `Ctx`, task nodes, `TestHost.tasks`) | 2 |
| 4 | `packages/dvui`, the desktop platform's Roc side, the 11 examples type-check | 3 |
| 5 | Native link smoke (glue, runtime hooks, op list) | 4 |
| 6 | Fibers, guard, canary, generic spawn ABI | 5 |
| 7 | Engine fork, tree sink, law, event driver (no DVUI) | 5 |
| 8 | DVUI walk v1 and dispatch on the testing backend; text sync | 0, 7 |
| 9 | Props, layout and styling; rect goldens | 8 |
| 10 | Scheduler I: task nodes, writes, reads, keys, ownership, cancel; simulation clock | 6, 7 |
| 11 | Scheduler II: scopes, spawn, combinators, `defer!`, `when!`, crashes, watchdog | 10 |
| 12 | HTTP, stdio, completion queue, `Ctx` reply effects | 11 |
| 13 | WebSockets: IO threads, frames, TLS (`tls-records`) | 12 |
| 14 | The real window loop | 9, 12 |
| 15 | Widgets 2, culling, focus, shortcuts, IME guard | 14 |
| 16 | Windows, themes, fonts, HiDPI | 15 |
| 17 | Debug checks, docs, release path B | 13, 16 |
| 18 | Later: WASM (`Io` on JSPI), `Html` re-exports, engine extraction | 17 |

### Phase 0: DVUI pin and a headless frame

- Work: root `build.zig.zon` with the lazy `dvui` dependency (9.1, `zig fetch --save`); `build.zig` option
  `-Ddesktop` and step `desktop-hello`; `platforms/desktop/host/hello.zig`: init DVUI's testing backend,
  run two frames with a label and a button, `dvui.testing.moveTo` + `click`, deinit.
- Tests: `zig build desktop-hello -Ddesktop` (Zig test).
- Exit: the test passes; `zig build test` without `-Ddesktop` still succeeds with an empty
  `ZIG_GLOBAL_CACHE_DIR` under `.tmp/` and the network off (web builds never fetch DVUI).

### Phase 1: C1, `Template` into core

- Work: `git mv platforms/web/Template.roc packages/core/Template.roc`, imports `core.X` → `X`;
  `packages/core/main.roc` exposes `Template`; `platforms/web/main.roc` imports `core.Template`;
  regenerate `platforms/web/host/roc_platform_abi.zig` and check the hashed record names it uses.
- Tests: `roc test packages/core/main.roc` (the 6 Template expects move with it); `zig build test`;
  `zig build e2e-web`; size table.
- Exit: all green; sizes equal (round 1: TodoMVC 235,125 B, counter 101,725 B).

### Phase 2: C3, C4, C7

- Work: `View.node`; doc comments of `Attr.roc`, `Out.roc`, `View.roc` and section 4.2 of
  `docs/BOINK_SIGNALS.md`; `Lens.local` and the `with_shared` parameter rename.
- Tests: core expects plus one for `View.node` (no `tbody`) and one for `Lens.local`; `zig build test`.
- Exit: green; sizes unchanged.

### Phase 3: C6, core tasks

- Work: `packages/core/Io.roc`, `Remote.roc` (from `.tmp/design/core/`); `Ctx.roc` (`start!`, `run!`,
  `latest!`, `cancel!` doc, `zoom` with the `Io` lifter, `none`, `finish!`); `View.roc` (`Task` variant,
  `task`, `task_of`, `load`, render and `is_blank` arms); `Lift.roc` (one arm, `lift_act_with` passes
  `Io.zoom`); `TestHost.roc` (`LTask`, `tasks`); `Template.roc` (op 15); `main.roc` exposes `Io`, `Remote`.
  Block platform: `ctx_for.start!` crashes with "this platform does not run Io tasks yet";
  `compile.zig` rejects code 15 with "task nodes need the desktop platform".
- Tests: core expects (the `TestHost.tasks` expect of the stub; a `Template` codes expect with a task node:
  `[1, 15, ...]`); `tests/desktop/scripted/tasktest.roc` and `whentest.roc` built and run with expected
  output; `zig build test`; `zig build e2e-web`; size table.
- Exit: all green; size growth per web app recorded, at most 0.5 KB (else make `start!` cheaper before going on).
- Done, then reworked (implementation notes, phase 3 follow-up): task nodes are `"task"` subscriptions
  (no `Task` variant, no op 15, no `compile.zig` change), `Ctx` has `send!` (with `Task`), `say!`, `access!`;
  `Io.of_task` builds a task's `Io`; `tests/desktop/scripted/ctxtask.roc` checks a lifted item task.

### Phase 4: `packages/dvui`, the desktop platform's Roc side, the examples

- Work: `packages/dvui/main.roc`, `Dvui.roc` (from `.tmp/design/ui/`); `platforms/desktop/main.roc`,
  `Host.roc`, `Task.roc`, `WebSocket.roc` (from `.tmp/design/platform/`, roc-websocket by release URL);
  `examples/desktop/*.roc` (the 11 apps of section 10, ported from `.tmp/design/apps/` and the round-1
  probes in `.tmp/design/uitests/`; base URLs from the flags); `tests/unit/desktop/` (Counter, Todos, Form probes; `TestHost.tasks`
  expects for dashboard, search, uploads, checks: which tasks a model runs). `build.zig`: step
  `desktop-check` (capped `roc check` of every example).
- Tests: `roc test packages/dvui/main.roc`, `roc test tests/unit/desktop/main.roc`, `zig build desktop-check`.
- Exit: every example checks with no warnings; all expects pass.

### Phase 5: native link smoke

- Work: generate `platforms/desktop/host/roc_platform_abi.zig` (6.6); `platforms/desktop/host/roc.zig`
  (`roc_alloc`/`realloc`/`dealloc` on glibc with a live counter, `roc_dbg`, `roc_expect_failed`,
  `roc_crashed` fatal for now, `callErased`, 64-bit `RocStr`/`RocList`); `platforms/desktop/host/main.zig`
  smoke mode: `roc_init`, `roc_view`, print `(code, n, a, b)` per op, call each text hole once with the
  init model; stubs for every hosted symbol (abort with the name). `build.zig`: `desktop-smoke`.
- Tests: `zig build desktop-smoke` compares the counter's printed op list with
  `tests/desktop/smoke/counter.ops` and the `text_of` hole result with `"0"`.
- Exit: links (no DVUI), output equal, 0 live allocations at exit.

### Phase 6: fibers, guard, canary, generic spawn ABI

- Work: `platforms/desktop/host/fiber.zig` (6.4: stacks, pool, `noinline` switch, entry trampoline),
  `guard.zig` (canary, `in_host`, SIGSEGV on `sigaltstack`, abandon trampoline, hand-declared
  `ucontext_t`), a minimal `sched.zig` (run queue, timer list, `spawn!`/`join!`/`take!` with thunk
  ownership: host owns the spawn closure, `take!` increfs, scope end decrefs). Test platform
  `tests/desktop/fiberpf/` (from `.tmp/design/ref/pf/`, `app.roc`, `genbig.py`).
- Tests: `zig build desktop-test-fiber`: Zig unit tests (switch from several call sites in one function,
  Debug and ReleaseSafe); modes 1, 4, 7 (functional), 2, 3, 5 (overflow, canary on and off) at
  `--opt speed` and `--opt dev`, each with `timeout 60`.
- Exit: mode 1 and 7: right results and 0 live; 2 and 3: `(Err(Crashed), Ok(100), Ok(..))`; 5 with the
  canary: 3 of 3 graceful; 10,000 children under 200 ms at `--opt speed`.

### Phase 7: engine fork, tree sink, law, event driver

- Work: `platforms/desktop/host/engine/{engine.zig, compile.zig, keyed.zig}` forked from
  `platforms/web/host/` for 64-bit with a comptime `Sink`; `tree.zig` (`Node`, `Style` shell,
  prototypes, splices, canonical dump), `props.zig` (name table, wire parsers, check lines for unknown
  names); law check against `roc_render` after each refresh; `script.zig` (the 8.2 language, driver part:
  `click`, `type`, `key`, `toggle`, `expect text`, `expect law`), firing events by `#id` straight into
  the engine. Main mode `--script <file>`.
- Tests: `zig build desktop-test` runs `tests/desktop/scripts/{counter,todos,signup}.txt`; hole-call
  counts per step are compared with the `TestHost` counts of phase 4.
- Exit: law holds after every step; counts equal; 0 live at exit.

### Phase 8: DVUI walk v1 and dispatch on the testing backend

- Work: `walk.zig` for `window`, `column`, `row`, `text`, `label`, `button`, `text_input`, `checkbox`,
  `spacer`, with `gap`, `align`, `Px`/`Fill`, padding, colors, radius, font size and `hover:bg`;
  `dispatch.zig` (queue after the walk, live-block check); `textsync.zig` (6.11); the driver now goes
  through DVUI's testing backend (`moveTo`, `click`, `writeText`, `pressKey`, `settle`).
- Tests: the phase-7 scripts through DVUI; `tests/desktop/scripts/textsync.txt` (the prototype's 7 checks:
  upper-casing model keeps the caret, `HELXYLO`, 4 splices, no echo, Enter clears, checkbox, innermost
  button wins).
- Exit: all scripts pass with the law; the 7 checks pass.

### Phase 9: props, layout, styling

- Work: the full prop table (`round2-ui.md` 2.2, 3.3): border-box sizes, min/max, justify spacers,
  `equal`, `grid`, `flow`, `stack`/`anchor`, `align_self`, border, shadow, opacity, fonts, `pressed:`,
  `focused:`, tokens and `theme` to `dvui.Theme`.
- Tests: `tests/desktop/goldens/*.txt`: rect dumps (`dvui.tagGet` after `settle`) at 640x480 for one
  layout per container kind; a theme switch rewrites only token-colored nodes (counted).
- Exit: goldens stable across 3 runs; check lines for bad props in a negative test.

### Phase 10: scheduler I

- Work: `sched.zig` (6.5): task nodes (`"task"` subscriptions: handler on mount, cancel on free), `Host.start!`, `write!`
  mode 0, `model!`, `env!`, `cancel_key!`, kinds 2, 3, 5, 12, 14; owners, anchors, key tables; block-free
  cancel (R6), self-staling writes (R7), stale reads (R9); budget (R13). `ops.zig` (call kinds). `sim.zig`:
  virtual clock and seeded ordering; `advance` in scripts.
- Tests: `zig build desktop-sim` with `tests/desktop/rules/*.roc` + scripts, one per rule R1 to R7, R9,
  R11, R13 (for example `r7_self_stale.roc`: a row task writes `Done`, its `show` hides, a later write in the
  same stretch is dropped); `search.txt` (debounce through `load`, and `ctx.latest!` + Stop); seeds 1 to 20.
- Exit: all pass on every seed; golden task traces stable.

### Phase 11: scheduler II

- Work: scopes (`scope_open!`/`close!`), `spawn!`/`join!`/`take!`/`first!` in the real scheduler, defers
  (mode 1, R8, applied through the anchor), `when!` (kind 13, R10), crash policy (R14) wired to phase 6's
  guard, watchdog and `max_tasks` (R15), the busy `when!` detector.
- Tests: rule apps and scripts for R8, R10, R12, R14, R15; `uploads.txt` and `checks.txt` with an in-script
  HTTP stand-in (`route` lines served by the sim world); `Task.all!`/`race!`/`timeout!` traces.
- Exit: all pass on seeds 1 to 20; a crash in one row leaves the others running, its defer turns it
  `Failed("stopped")`; 0 live allocations except the logged leak of the crashed task.

### Phase 12: HTTP, stdio, completion queue, `Ctx` reply effects

- Work: `completions.zig` (MPSC + waker), `net/http.zig` (6.7), `stdio.zig` (reader and writer threads),
  kinds 1, 10, 11, 15, 16; R16, R17; `BOINK_CA_FILE`. `tests/desktop/servers/http_server.py`.
- Tests: `zig build desktop-net`: dashboard (5 at once, one 503, one slow past its 5 s timeout), search,
  uploads, checks, signup (`ctx.request!` reply), stdio and lines with piped stdin (stdout compared, exit
  code 0), all against the local HTTP and HTTPS server; cancel aborts an in-flight request (server sees
  the connection close).
- Exit: all pass; no completion is applied to a canceled wait (counter in debug builds stays at 0 misuse).

### Phase 13: WebSockets

- Work: `net/ws.zig` (6.8), `net/frame.zig`, `net/handshake.zig`, `zig/tls-records` (6.9, a standalone
  package), kinds 20 to 28, connection ownership by scope.
- Tests: `zig build desktop-net` adds: echo (text, 70,000-byte binary, close from either side), ping
  server (Ping answered while Roc computes for 2 s), 3 connections + 5 HTTP at once, canceled `receive!`
  loses nothing, `wss://` on the TLS echo server, KeyUpdate against `openssl s_server`, chat and ticker
  scripts; `-Ddesktop-tsan` duplex run (2,000 messages).
- Exit: all pass; TSan 0 warnings; the 20,000-message duplex run 0 bad.

### Phase 14: the real window loop

- Work: `loop.zig` (6.3) with SDL3: `waitEventTimeout`, waker `dvui.refresh`, timers in the wait, frames
  only on demand; `LIBDECOR_PLUGIN_DIR` handling; `desktop-window` step with a scripted input file.
- Tests: `zig build desktop-window -Ddesktop` (X11, 5 s): the same dispatch log as the headless script;
  idle CPU 0 over 5 s with an open socket (`/proc/<pid>/stat` utime+stime delta); a write from a
  fiber shows within one frame.
- Exit: passes under X11; manual Wayland run documented.

### Phase 15: widgets 2, culling, focus, shortcuts, IME guard

- Work: `text_area`, `password`, slider, select, image (I/O thread load), icon, tooltip, scroll and culling
  (6.12), disabled, `tab_index`/`no_tab`/`autofocus`/`on_focus`/`on_hover`, key subscriptions and
  shortcuts, the composing guard.
- Tests: headless scripts per widget; culling: 100k-item keyed list, insert, remove and move while
  scrolled, anchor kept, frame under 2 ms (ReleaseSafe); a manual IME check (ibus) noted in the doc.
- Exit: scripts pass; culling numbers met.

### Phase 16: windows, themes, fonts, HiDPI

- Work: child OS windows (hoisting, `osWindow`, `on_close`, limit raised), per-window themes, `font_face`,
  content scale.
- Tests: headless open and close of a second window by the model (testing backend permitting, else
  manual); theme switch restyles built-in widgets (counted).
- Exit: passes; child window close semantics as 6.13.

### Phase 17: debug checks, docs, release

- Work: the remaining 6.14 checks, `BOINK_TASKS_ON_MAIN`, a debug overlay of task counts and errors; user
  docs (`README.md` section, `docs/DESKTOP.md` from sections 4 and 5); path B (prebuilt `libhost.a`,
  `targets/x64glibc/`, `roc build` alone) and the bundle in `scripts/release.sh`.
- Tests: `roc build` of an example with the bundle URL runs on a clean container.
- Exit: release smoke passes.

### Phase 18 (later): the web

- `Io` on the block platform with JSPI (`call!` = `Host.wait!` plus status 2; `write!` with env as a reply
  apply; `model!`; `start!` = `runTask`), `Task` over JSPI tasks, `WebSocket` over the browser's, `"task"`
  subscriptions in the runtime; `Html` re-exports `task`, `task_of`, `load`; extract the shared engine into
  `hostlib/engine/` behind the full web suite.
- Status: the `Io` part, the `"task"` subscriptions and the `Html` task handlers and task nodes are done
  (implementation notes, "Phase 18 (part): Html task handlers"), and so are `pf.Task` over JSPI tasks,
  `pf.WebSocket` over the browser's, and the rules R1, R12 and R13 on the web, R9 and R15 in part
  (implementation notes, "Phase 18 (part 2): web Task, WebSocket"), and the engine is shared by both
  hosts in `hostlib/engine/` (implementation notes, "Phase 18 (part 3): shared engine"). Phase 18 is done.

---

## Implementation notes

Deviations and findings from implementing the phases. One entry per deviation.

### Phase 1

- **Glue not regenerated.** No checkout of the Roc source at nightly-2026-11-18-a520eed is on the machine;
  the nearest (`roc-1115`) has a different `ZigGlue.roc` (new erased-callable fields, `RocOpaqueList`), so
  its output must not replace the committed glue. Regenerating with it into `.tmp/` shows the type part is
  unchanged by the move: the same `Template` struct and the same hashed record names
  (`__AnonStruct_68bb6c7b15edbf44`, `b8e8ab7c4654697`, `64f74e7884c6c089`, `b2089083ec4d1f54`, the ones
  `host.zig` uses). So `platforms/web/host/roc_platform_abi.zig` is kept as is.
- `scripts/release.sh` no longer copies or bundles `Template.roc` with the platform; it ships in the core
  bundle (all `packages/core/*.roc`).
- Pre-existing, not caused by these phases: `examples/tasks_l3/app.roc` and `tests/e2e/task_logic_test.roc`
  crash the Roc compiler (SIGSEGV in `lambda_solve`, post-check) at `--opt=speed` and `--opt=dev`,
  deterministically, on the unchanged tree too; `--opt=size` builds. So `zig build test` and `zig build
  e2e-web` fail at `apps` before and after. The phase runs used the steps' commands directly (the node
  harnesses, and `scripts/e2e-web.sh` with `build/speed/tasks.wasm` copied from the size build and a
  build-then-exec `roc` shim for the inotify limit).

### Phase 2

- `View.node`, `Lens.local` and the `loc` rename as designed. C4 doc changes went into the doc comments
  of `Attr.Hole`, `Attr.On`, `View.Sub`, `View.render`, `Out.Text` and into the type table and choice
  table of section 4.2 of `docs/BOINK_SIGNALS.md`.

### Phase 3

- **Op 15 was in the attribute range.** The block compiler treats every code `>= 10` after an element as
  an attribute, so a task node as an element's first child would have been eaten as an attribute
  (silently, no rejection). Now codes 10 to 14 and 20 and up are attributes and 15 to 19 are nodes
  (`compile.isAttr`, `Template.Op` doc). The desktop engine fork must use the same rule.
- **Rejection by a pre-scan, not an error in `compile`.** An error union through the recursive compiler
  cost the host 1,168 B in every app; `compile.hasTask` (one loop over the ops, before `compile`) costs
  about 145 B. The host logs "task nodes need the desktop platform" and traps. `compile` itself treats op
  15 as a node with no DOM output.
- `tests/desktop/scripted/` programs have the header `app [main!] { core: "../../../packages/core/main.roc" }`
  (the default Echo platform with a package works); `run.sh` builds each, runs it with a 60 s limit and
  compares with `<name>.expected`. `zig build test` runs it and also `roc test packages/core/main.roc`
  (the other `roc test` runs reach only the core modules they import).
- **Exit criterion not met: size.** Growth per web app is +1.2 KB (no lifted part) to +7.1 KB (apps with
  `each`/`focus` parts), sum +71 KB over 24 apps (table in the phase report). Measured causes (TodoMVC,
  counter, experiments in `.tmp/exp/`): the `Io` lifter in `Lift.lift_act_with` (`Ctx.zoom`'s `start!`
  closure calls `Io.zoom`): about 3.3 to 3.7 KB per app with lifted parts, emitted for every lift
  instance whether or not a handler starts a task (even an `Io.zoom` that zooms only `model!` costs
  1.3 KB); the `start!` field itself: 0.5 KB (counter) to 1.3 KB (TodoMVC); the `Task` arms: lowering
  0.3 KB, `lift` 0.2 KB, render and the rest about 0.3 to 0.5 KB. The Roc compiler emits the body of
  every closure that is built, also one that no code path calls, so "dead" task support costs code on
  the web. Making `start!` cheaper within this design does not reach 0.5 KB: the cost is the typed part
  `Io` of each lift instance. Open for a decision (see the phase report).

### Phase 3 follow-up: task support at no web cost

Decision: keep the API of section 4 (apps unchanged), change how core represents and lifts it. Every web
app is now **smaller than before phase 1** at `--opt=size` (345 B to 572 B, sum -12,137 B over 24 apps;
`.tmp/sizes/f.txt`). At `--opt=speed` (lambda-set specialization) 17 apps are byte-equal to before phase 1,
5 are smaller (up to -293 B), and the users of the experimental `Await` grow: await +3,443 B, promises
+1,120 B, calculator +235 B (the `Send` union's `Task` case is specialized per handler type). Accepted:
the budget is on the size table, and `Await` is experimental (JSPI).

- **Cost model (measured, `--opt=size`).** A size build uses boxy lowering (`--specialize=no` is the
  default outside `--opt=speed`): every lambda instance built anywhere costs its body, an erased wrapper,
  a registration and a layout in the sidecar, even if never called. Measured: a new lambda in `Ctx.zoom`
  about 0.6 KB per part type; a pass-through `Ctx` field 0.4 to 0.65 KB (the web closure, the record
  slot in every function that builds or drops a `Ctx`); a new `Ctx.Effect` variant 0.3 KB (about 0.7 KB
  of data); a closure field that returns a value with the model and a `Payload` (`send!` returning a
  part) +24 KB (a boxy call path); a `Str` parameter added to a field 0.25 KB; a crash closure on the web
  0.2 KB more than a top-level crash function. Experiments: `.tmp/x/` (trees `t-*`, size tables
  `out/*.txt`, `fnsizes.py`/`msdiff.py` for per-function diffs of `--debug` builds).
- **Task nodes are `Sub` nodes** (3.1): `Sub("task", "name key", On("task", 0, With(start)))`, and
  `task_of` is a `Switch` on the key over one. The `Task` variant, its arms in `lift`, lowering, render,
  `is_blank` and `TestHost`, op 15 and the host pre-scan are gone (0.6 KB to 1 KB per app, plus 145 B of
  host). The runtime (`www/runtime.js`, JavaScript, not in the wasm) throws "task nodes need the desktop
  platform" for kind `"task"`. `compile.zig` is back to "codes 10 and up are attributes".
- **No `Io` lifter.** `Ctx.zoom(ctx, z, d)` takes the `Lift` zoom itself (the `|f| lift_reply(f, z)`
  wrapper closure of `lift_act_with` is gone: -0.33 KB in TodoMVC) and lifts one closure for tasks,
  `access!` (3.1): reads use `z.get`, writes reuse `lift_reply`, the env comes from the caller. Core
  builds a task's `Io` at start (`Io.of_task`, instantiated only for model types that start tasks), so
  `Io.zoom` and its recursive `start!` are gone. Rejected, measured: `access!` returning `(s, env)` (+0.23
  KB), a separate reader (`List(U64) => s`) plus a `Write` effect (+0.3 KB), `send!` returning a value
  (+24 KB), fields `call!`/`model!`/`start!` (+1.8 KB counter, +3.5 KB TodoMVC), a key parameter on the
  task field (+0.25 KB), folding `say!` into `send!` (+0.4 KB).
- **`send_task!` merged into `send!`** (`Ctx.Send(s) : [Reply(effect, reply), Task(task)]`): one zoom
  closure instead of two (it calls `lift_send`, a top-level function with the `match`: -0.2 KB more than
  the `match` inline), one web closure instead of two. This is what pays for `access!` and more. Without
  it (`send_task!` and `access!` as fields) eight apps were 0.53 to 0.6 KB over.
- **Host operations, keys and env through `Await`.** A `Ctx` task is a `Task(|aw| ..)`; `Io.of_task` maps
  `call!` kind k to `Await` kind 100 + k (num and text packed after the body) and reads the env with
  kind 99, so the web pays nothing for them. The desktop platform answers both in Roc (`await_for` in
  `.tmp/design/platform/main.roc`). `ctx.latest!(key, ..)` cancels the key now (`say!` 1) and the task
  takes the key first (new host kind 17, 5.3); a task's end write is the identity (the desktop applies
  it; a no-op write).
- **Desktop host contract changes** (for phase 6 on): a subscription of kind `"task"` replaces op 15
  (call its handler when its block mounts, with event data ""; cancel its tasks when the block is freed;
  `task_of` is an ordinary `switch`); call kind 17 "take a key"; the platform's `ctx_for` has `send!`
  (`Reply`/`Task`), `say!`, `access!` (`.tmp/design/platform/main.roc`).
- Validation: core `roc test` 26 pass (3 new: `Io` answer unpacking); `tests/unit` 60 pass; platform 25
  pass; `compile.zig` tests 11 pass; scripted `tasktest`, `whentest` and new `ctxtask` (a task node in an
  `each` item reads and writes the item at the env of the call, after a keyed move; `defer!`; a host
  operation through `Await`) pass; Joy node harnesses 443 pass; browser suite 38/39 (`task_logic_test`
  is the known compiler crash at `--opt=speed`, unchanged); the 8 design apps, `uitests` and the 6
  `webapps` in `.tmp/design/` check clean on the updated stubs.

### Phase 4

- **Files.** `packages/dvui/{main.roc, Dvui.roc}` (the `Ui` stub renamed: module `Dvui`, release name
  `boink-dvui`, apps `import dvui.Dvui`); `platforms/desktop/{main.roc, Host.roc, Task.roc,
  WebSocket.roc}` (roc-websocket 0.0.7 by its release URL, checked against `roc-websocket/README.md`);
  `examples/desktop/` (the 11 apps of section 10); `tests/unit/desktop/{main.roc, Counter.roc, Todos.roc,
  Form.roc}` (the round-2 probes on `Dvui`); `tests/desktop/check.sh` and the `desktop-check` step.
- **`TestHost.tasks` expects live in the apps, not in `tests/unit/desktop/`.** A package cannot import an
  app, and a copy of a view would drift. `roc test examples/desktop/<app>.roc` runs an app's expects
  (the platform's hosted functions are never called by them), so `dashboard`, `search`, `uploads`,
  `checks`, `chat` and `ticker` carry expects on their real views (which tasks a model runs, with which
  keys, after a click, an input, a blur or a write). `tests/unit/desktop/` has the Counter, Todos and
  Form probes (vocabulary, hole counts). `counter`, `todos` and `signup` are the probes as apps.
- **Arguments.** `init!` gets the command-line arguments after the program name, joined by newlines.
  Each network app takes its base URL from the first one (`Args.first_or`, default the public example host):
  `dashboard` `<base>/<region>`, `search` `<base>/?q=`, `signup` and `checks` `<base>/signup` and
  `<base>/validate/<field>`, `uploads` `<base>/f<n>`, `chat` `<base>/api/history` and the sockets on the
  same host (`ws_base`: `https:` to `wss:`, `http:` to `ws:`), `ticker` `<base>/<exchange>` (and its
  `/ws`, `/snapshot`) when an argument is given. Where a task's `Io` is a row (`uploads`, `checks`), the
  URL is stored in the row at creation: the item's `Io` cannot read the root model.
- Every app's root is a `Dvui.window` (the stubs of rounds 2 and 3 had a bare `column`); test selectors
  (`Dvui.id`, `Dvui.class`) were added where expects need them.
- **Stub bug fixed:** `WebSocket.check` read `clean` as `r.body == [1]`; the body is `[clean, by]`
  (5.3), so a clean close was reported unclean. Now `r.body.get(0) == Ok(1)`; expects added in
  `WebSocket.roc`.
- **Compiler bug: an `expect` in `platforms/desktop/main.roc` makes `roc test` crash** (SIGTRAP, no
  message), even `expect no_payload(7).status == 7`; expects in the platform's other modules run. The
  block platform's `main.roc` has none either. So `main.roc` has no expects (`le_bytes` is covered by
  the core `Io` answer expects through `Io.of_task`).
- `desktop-check` also builds every example with `roc build --target=x64glibc --opt=speed` (into
  `build/desktop-check/`): lambda-set specialization is where the compiler crashed on this platform
  (phase 5 notes), and `roc check` does not reach it.
- Results: `roc check` of the 11 examples: no errors, no warnings; `roc test`: `packages/dvui` 36
  pass (18 `Dvui` expects, the rest core), `tests/unit/desktop` 44 (7 probe expects), platform 27
  (2 `WebSocket`), the six apps with expects 47 or 48 each; all 11 examples build at `--opt=speed`,
  `dev` and `size`. `zig build desktop-check`: 27 s.

### Phase 5

- **Files.** `platforms/desktop/host/roc_platform_abi.zig` (glue), `roc.zig` (allocator, live counter,
  guard hooks, `RocHost`, `callErased`, the `Glue` that `sched.Sched` takes), `hosted.zig` (a stub for
  each of the 13 hosted symbols: `guard.enterHost()`, then a fatal exit with the symbol's name),
  `main.zig` (smoke mode); `tests/desktop/smoke/counter.ops`; step `desktop-smoke`.
- **Glue** generated with `roc glue <roc-norm9>/src/glue/src/ZigGlue.roc` (no checkout at a520eed;
  the same generator as `tests/desktop/fiberpf/glue`, see `impl-notes-host.md`). Names the host uses:
  op record `__AnonStruct_abc85d7b07eebe63` (88 bytes: `a`, `act`, `b`, `branch`, `keys`, `text`, `n`,
  `code`), call argument `__AnonStruct_68bb6c7b15edbf44` (64 bytes: `env`, `ev`, `model`, `block`),
  `Host.call!`/`Host.ws!` answer `__AnonStruct_9106d6e78a7e5106`. Regenerate after any change of a
  hosted or provided signature.
- **Three compiler crashes, worked around in the platform's Roc** (nightly-2026-11-18-a520eed, `roc
  build --target=x64glibc`; `roc check` and `roc test` pass on all of them):
  1. A closure local to `send_effect!` that captures `reply` (`write_reply! = |io, p| ...`) and is
     called inside the task box: every app crashed at every `--opt` (SIGTRAP at dev and size, SIGSEGV
     in post-check `monotype` at speed). Now a top-level `write_reply!(io, reply, p)`.
  2. `await_for` built `io = io_for(block)` and called `io.op!`/`io.now!` in its `Await` closure:
     SIGSEGV in `monotype` at `--opt=speed`. It now calls `Host.call!` directly (same kinds).
  3. `Task.race!` over a list of two *different* closures (as `timeout!` did): SIGSEGV in post-check
     `lir_gen` at `--opt=speed` (`dashboard`). `timeout!` is now two `spawn!`s and `first_of!`. An app
     that calls `race!` (or `all!`) with closures of different lambda sets still hits it: **open**,
     needs a minimal report upstream. `all!` over `list.map(|x| |c| ...)` (one lambda) is fine.
     (Since fixed in `spawn!` and reported: "Compiler workarounds" below.)
- **Smoke output** (`<app> --smoke [args]`): one line per op, `code n "a" "b"`, indented by tree depth;
  a hole outside an `each` item is called once with the init model and prints ` = "value"` (text,
  attribute, show, switch); an `each` prints its keys; a switch's branch for its key prints below it;
  then `render "<static render>"` and `live <n>` after the template, the render and the model are
  dropped (exit 1 when `n` is not 0). Handlers and subscriptions are not called. The counter's golden
  has the `text_of` hole `= "0"` and `live 0`.
- `desktop-smoke` builds the counter at `--opt=speed`, `dev` and `size` and compares each with the one
  golden: all three equal, 0 live. Host link: 11 to 12 s each (ReleaseSafe, 460 MB max RSS). The same
  host run by hand on `todos`, `search` and `uploads` (built by `desktop-check`) also ends with `live 0`.
- `zig build test` (web side) after both phases: 92 of 97 steps succeed; the one failure is the known
  compiler crash on `examples/tasks_l3/app.roc` at `--opt=speed` (`lambda_solve`, phase 1 notes), which also
  skips the Joy node harnesses that depend on `apps`. Core 76, `tests/unit` 60, block platform 25,
  scripted `ctxtask`/`tasktest`/`whentest`, Zig unit tests and node harnesses 15/15 pass. No core,
  `packages/html` or block-platform file was changed in phases 4 and 5.

### Phase 7

- **Files.** `platforms/desktop/host/engine/{engine.zig, compile.zig, keyed.zig, lis.zig}` (the fork;
  `keyed.zig` and `lis.zig` are copies, `lis.zig` from `hostlib/`), `tree.zig` (the sink), `props.zig`
  (Style shell and name table), `script.zig` (driver), `main.zig` (`--script <file>`); test app
  `tests/desktop/apps/lists.roc`; scripts `tests/desktop/scripts/{counter,todos,signup,lists}.txt`; step
  `desktop-test-engine`. `hostlib/`, `platforms/web/`, `packages/` and `examples/` are unchanged.
- **The engine is generic, its state is not per instance.** `Engine(Sink)` keeps the block host's
  container-level globals (one engine per process), so the port stayed line by line: blocks, cells,
  handles with generations, env, refresh rule, reconcile, handler modes, `verify`/`dbgKeys`. Dropped:
  the wasm exports, the JS effect queue and replies (the scheduler's, phase 10), the style-attribute
  groups (the tree keeps each style hole), the model capture check (needs allocator headers, last in 6.14).
- **The compiler emits node prototypes, not HTML.** Every node is a prototype in pre-order and its ref is
  its index, so a block's nodes are `base + 0 .. base + n` and the sink indexes its node pool by handle
  (handle 0 is the root container). Attributes stay in op order with their kind, so the canonical dump
  prints them exactly as `View.open_tag`. Static texts are not joined and children of HTML void tags are
  kept (as `View.render` prints them). Same op codes and "codes 10 and up are attributes" rule.
- **A text hole is a `text` node with a text cell**, not an anchor (6.10 table): the walk draws it.
- **Subscriptions are zero-size nodes** (kind `sub`, or `task` for kind "task"), so task nodes have a
  document order (`TestHost.tasks`) and the driver can address them by selector like `TestHost`
  (tag = kind, event = kind). `Sink.sub(node, block, index, kind, arg)` / `unsub(block, index)`.
- **Sink interface** (what phase 8 reads and phase 10 hooks): `template(ti, descs, attrs)` once per
  template (ownership of the descriptor slices passes; they borrow the Roc op strings, which the engine
  keeps alive), `clone(ti, base, before)`, `text(node, bytes)`, `attr(node, attr_index, hole_kind, name,
  bytes, flag)`, `on(node, event, block, handler)`, `sub`, `unsub`, `move(first, last, before)`,
  `remove(first, last)`; `before` NONE is the end of the root.
- **Task nodes are recorded, not started.** `Tree.task_events` gets `{mount|free, block, index, node,
  arg}` in engine order; the driver's `fire task task ""` calls a starter as the scheduler will
  (`engine.fire(block, index, "")`). The hosted `roc_start` and `roc_cancel_key` are phase-7 recorders
  (`hosted.started` keeps the boxes, dropped at exit) so `on_click_with` + `ctx.post!` works; every other
  hosted function is still the fatal stub.
- **Hole-call counts** (`expect calls`) count holes and keys holes, which is what `TestHost.evals` counts
  (verified: new expects in `tests/unit/desktop/Todos.roc` `[4, 7, 7, 7, 9, 5]` and `Form.roc` 9 equal the
  engine's numbers for the same steps; the counter's 1 matches `Counter.roc`).
- **The examples have no reorder or filter**, and `examples/desktop/` was off limits, so keyed moves
  (sort, reverse, rotate, last-to-front: `expect kept` proves the item nodes keep handle and generation),
  a filtered `each` (items leave and come back), a `switch`, `task_of` key changes, a `show`n task node and
  an `every` subscription are in `tests/desktop/apps/lists.roc`. Finding: a filtered lens over an `each`
  must round-trip the core's `take!`/`put` of an item for effectful (`With`) handlers (swap to the end,
  drop, append, swap back); a "put back by id" setter loses the item. The test app's lens fills the
  visible places in order.
- **Script language** (driver part of 8.2): `args`, `click`, `type` (also sets the node's `edit` buffer and
  focuses it), `submit`, `key enter` (submit on the focused node; other keys are phase 8), `toggle`,
  `slide`, `pick`, `fire SEL EVENT "data"`, `mark`, and `expect text|texts|attr|checked|count|calls|law|
  html|tasks|task_log|kept|started|blocks`. `# ` starts a comment (`#id` is a selector); `@n` picks a match.
  After the mount and every event: the law (dump == `roc_render`), the engine's convention report and
  the tree's check lines must be empty. At the end everything is unmounted: 0 live Roc allocations and
  0 live tree nodes, or exit 1.
- **Prebuilt host: link cost ~0.1 s per app instead of ~11 s.** The 11 s was compiling the host (and
  std) per app, not linking: a tiny `entry.zig` root plus a host static library still took ~10 s per app
  (and the library carried a second `main`). Now `desktop-test-engine` compiles `main.zig` once with
  `b.addObject` (~15 s, cached) and links each app with `zig cc host.o app.a` (0.03 to 0.1 s cached).
  `desktop-smoke` is unchanged (it still compiles per app). The whole step: ~30 s cold, 8 runs.
- **Dirty flags.** Each sink write marks the node `layout`/`paint`/`state` (props carry their class in
  the table) and `subtree` on its ancestors, and sets `Tree.dirty`; nothing clears them yet (the walk).
- Results: `zig build desktop-test-engine`: unit tests (compile 4, keyed 10, props 1, tree 2 + imports)
  pass; at `--opt speed` and `dev`: counter 6 events, todos 19, signup 10, lists 21, law after each, live 0,
  tree nodes left 0. `roc test tests/unit/desktop/main.roc`: 46 pass. `zig build desktop-smoke` passes.

### Phase 8

- **Files.** `platforms/desktop/host/walk.zig` (walk, records, dispatch, `syncValue`), `main_dvui.zig`
  (the DVUI host's root: `main.zig`'s `main` plus `pub const use_dvui`), `script.zig` (the DVUI driver
  `Dv`); test app `tests/desktop/apps/textsync.roc`, script `tests/desktop/scripts/textsync.txt`; step
  `desktop-test-dvui` (`addDesktopTestDvui` in `build.zig`). `tree.zig` and `props.zig` are unchanged.
- **One file, not three.** The plan's `dispatch.zig` and `textsync.zig` are parts of `walk.zig`: the
  record queue is filled by the walk and emptied right after it, and the splice runs inside the entry's
  walk (between `init` and `processEvents`); splitting them would only pass the arena and queue around.
- **Two drivers, one script language.** `script.zig` checks `@hasDecl(@import("root"), "use_dvui")` at
  comptime: built from `main_dvui.zig` every event step goes through DVUI; built from `main.zig`
  (`desktop-test-engine`, `desktop-smoke`, no DVUI fetched) events go straight into the engine as in
  phase 7. The same four phase-7 scripts pass under both, unchanged, with the same `expect calls`.
- **Driver mapping.** Selector, then the DVUI tag `n<handle>` of the node (every widget gets one; not the
  `Dvui.id`, which need not be unique, e.g. item rows), then: `click`/`toggle` = pointer to the tag
  rect's center + left click; `type` = focus (click unless focused), `ctrl+a`, `writeText` (or
  `backspace` for ""); `submit` = focus + Enter; `key` = any `dvui.enums.Key` with `ctrl+`/`shift+`/
  `alt+` to the focused widget; then `settle` (frames until DVUI asks for no refresh). A step that
  targets a node fails unless that node's widget ran the event (`DVUI delivered no "click" to node ..`).
  New: `write "text"` (at the caret), `click_at SEL DX DY` (no target check), `expect dispatched`
  (`event tag#id data` per record of the last step), `expect edit`, `expect splices`, `expect focused`,
  `expect disabled`. After every DVUI step also: no live node is dirty and `Tree.dirty` is false.
- **Deviation: sliders and selects are not driven through DVUI yet.** `slide`, `pick` and `fire` on an
  element inject a synthetic widget result (`Walker.inject`) that is queued with the next frame's
  records and dispatched after the walk like a real one. Dragging a slider to an exact value and
  picking from the dropdown's floating menu are phase 15 (widgets 2). Both widgets are drawn
  (`dvui.slider` on a copy of the number, `dvui.dropdown` over the `option` captions, the `selected`
  key mapped to an index) and their real results become `change` records. `fire` on a subscription
  calls it outside the frame (5.4 step 2), then settles.
- **Kinds walked.** v1 plus what the examples need: `scroll` (a `ScrollAreaWidget` around a vertical
  box, DVUI's own scroll state, no culling: phase 15), `separator`, `text_area`, `slider`, `select`.
  `flow`, `stack`, `grid` and unknown tags walk as a column, `image` and `icon` draw nothing (phases 9
  and 15). A `window` is a vertical box filling the DVUI window; every top-level window is walked into
  the one DVUI window (child OS windows: phase 16). The DVUI window's size is the first window node's
  `size`, else 640x480. Text of a `label` and `checkbox` is its descendants' text joined (arena).
- **Colors.** Tokens resolve against the nearest window's `theme` string per walk (`name=#rrggbbaa`);
  an unthemed token (signup's `primary_dark`) gives DVUI's default. `dvui.Theme` from tokens is phase 9.
  Also applied: gap, align/align_self, Px/Fill (border box), min/max, padding, border, radius, bg, fg
  (inherited), font size, bold, italic, `hover:bg` (containers: drawn from last frame's `hovered`;
  buttons: `color_fill_hover`), `pressed:bg` on buttons, tab_index.
- **Disabled.** Button `grayed`; every widget `tab_index = 0`; results dropped in the walk (counted,
  `expect disabled`); a disabled entry's edits are not sent and its buffer is re-synced to the cell.
- **Hover** of a clickable or `hover:`-styled container is host state set in the walk; a change calls
  `dvui.refresh` and queues a `hover` record (runs only if the node has `on_hover`).
- **Fonts: stb_truetype, not FreeType.** The step's DVUI instance has `freetype = false` (plus
  `tree-sitter`, `tiny-file-dialogs`, `accesskit` off), so all C code (stb) is inside the host's static
  library and `zig cc host.a app.a -lm` links. `desktop-hello` keeps DVUI's default (FreeType from
  source). Phase 14 decides the real window's font engine.
- **Static library, not object.** The DVUI host is `b.addLibrary(.static)` of `main_dvui.zig` (Zig plus
  DVUI's C sources; ~19 MB), compiled once per build configuration; each app is only linked. An object would miss
  the C sources of the `dvui` module.
- **DVUI's `testing.init` is test-only** (it reads `std.testing.environ`); the driver builds the testing
  backend and `dvui.Window` itself (light scheme, Windows keybinds, as `testing.init` does) with
  `dvui.io` from `std.Io.Threaded.init_single_threaded`, and uses `testing.moveTo`/`click`/`writeText`/
  `pressKey`/`settle`, which are not.
- **Verified by mutants** (`.tmp/mutant.sh`, not a step): without the caret mapping in `syncValue`
  textsync fails at `y` (`HELXLOy`); without clearing `text_changed` after a splice it fails at the
  first type (`input .. HELLO` echoed).
- Results: `zig build desktop-test-dvui -Ddesktop` at `--opt speed` and `dev`: counter 6 events, todos 19
  (4 splices), signup 10, lists 21, textsync 10 (4 splices, 1 disabled click dropped; the prototype's 7
  checks: click count, typed `input` and upper-cased buffer, caret kept `HELXYLO`, one splice per
  changed cell and none for a cell equal to the buffer, Enter submits and clears, checkbox from the
  model's cell, inner button wins and the row's own area fires the row); law after every step, live 0,
  tree nodes left 0. `zig build desktop-test-engine` still passes (8 runs).

### Phase 9

- **Files.** `platforms/desktop/host/walk.zig` (options, containers, themes, text, states),
  `props.zig` (`weight` is tri-state, family names checked, a test that every prop name of
  `Dvui.roc` parses), `tree.zig` (a host-only `pressed` flag; `check` public for the walk's
  `font_face` lines), `script.zig` (`expect rects|styles|restyled|themes`, `checks`), `build.zig`
  (`layout` joins `desktop-test-dvui`, run in DVUI's `src/fonts` directory); test app
  `tests/desktop/apps/layout.roc`, script `tests/desktop/scripts/layout.txt`, goldens
  `tests/desktop/goldens/layout-*.{rects,styles}`. `packages/dvui` is unchanged: its vocabulary
  needed no fix.
- **Containers.** `column`/`row` are `BoxWidget`s (`equal` is `equal_space`), `flow` a
  `FlexBoxWidget` (gap as `border_collapse = -gap` on both axes; `justify(Center)` centers, every
  other justify is `Start`: DVUI has no more), `stack` an `OverlayWidget` (a child's `anchor` is its
  gravity on both axes, default top left), `grid(cols)` a vertical box of horizontal `equal_space`
  rows; `window` a box that fills the DVUI window. Unknown tags walk as a column.
- **Host layout.** Gap: a margin before every child but the first. In an `equal` box and a grid
  row the gap is split instead (`k/n` before, `(n-1-k)/n` after child `k`), so equal slots give
  equal content sizes and `n*w + (n-1)*gap` fills the box exactly (golden `#eq`, `#grid`).
  `justify`: expanding spacers (Center: before and after, End: before, Between: between, Evenly:
  everywhere); none when a child is `Fill` on the main axis or the box is `equal` (the design's
  "has no effect"; no check line). Grid: the last row is padded with empty cells so columns line
  up. Cross-axis gravity from `align`/`align_self` only in boxes, never a main-axis gravity (in a
  DVUI box that takes the child out of packing).
- **Border-box sizes count the widget's own defaults.** `Px`, `min_*`, `max_*` subtract the node's
  padding and border, or, when the props set none, the widget's DVUI defaults (button padding 6,
  entry padding 6 and border 1, slider padding 2, checkbox padding 6): `width(Px(200))` on a text
  input is 200 wide, not 214. `min_size_content` is both axes, so an axis the props leave open
  keeps the widget's default min (an entry's 14 Ms by one line, a slider's 20): without that a
  `width`-only entry was 14 px high. A state border of another width (`focused(border(2, ..))`)
  keeps the border box: the content shrinks by the difference (no layout jump on focus).
- **Text.** `text` and `label` have no padding of their own (DVUI's label has 6; the design's
  "zero default margins" extended to text, so a label is its line). `Clip`/`Ellipsis`:
  `labelNoFmt` with `ellipsize` off/on; `Words` and `selectable`: a `TextLayoutWidget`
  (`break_lines` for `Words`) without its default background. Font props inherit down the walk
  (family, size, weight, italic, fg); `weight(Regular)` under a bold parent is regular again
  (`Style.bold` is now `?bool`). `font(family)` uses any family DVUI knows: the theme's embedded
  ones ("Vera Sans", "Vera Sans Mono") or a `font_face` one. `font_face(family, path)` on a window
  reads the file once and calls `dvui.addFont`; a missing or bad file is a check line. The path
  is relative to the working directory (phase 16: relative to the app). One file per family:
  bold and italic of a `font_face` family fall back to DVUI's synthesis.
- **Colors and themes.** A window's `theme` is parsed once per walk of the window into tokens; a
  token value may name another token of the same theme (`accent=@primary`) or a well-known DVUI
  theme field. An unthemed token resolves to the well-known field of the current DVUI theme
  (`@primary` without a theme is DVUI's highlight), else to the widget's default. The **first
  window's** tokens become the DVUI theme (`buildTheme`: surface, text, border, primary, control,
  control_text, danger, focus, selection as in `round2-ui.md` 3.3; derived hover/press colors
  cleared; `dark` from the surface's luminance), one `dvui.themeSet` per change of the `theme`
  value (`expect themes`). Other top-level windows resolve their own tokens but share the DVUI
  theme until phase 16 gives each its OS window.
- **Styling.** bg, fg, border, radius, `shadow` (`box_shadow`, blur as `fade`, alpha 1), `opacity`
  (`dvui.alpha` around the subtree, restored after). State props: containers use last frame's
  host state (`hovered`, `pressed` = `dvui.captured`, `focused` = **focus within**: a focusable
  widget below has the focus; DVUI containers never take focus themselves), order hover, focus,
  press (the last wins), bg/fg/border, applied before the box draws; a change asks for one more
  frame. Buttons: hover/press fill and text through DVUI's `color_*_hover/press`; focus bg/fg and
  the three state borders set on the widget's options after `processEvents`. Entries: `focused:`
  from last frame's focus (an entry draws its background in `init`). Checkbox, slider, select:
  hover/press fills through DVUI, `focused:` from last frame. Disabled widgets other than buttons
  (DVUI's `grayed`) draw at half alpha.
- **Also wired** (cheap, used by the test app, not asserted beyond running): `tooltip`/
  `tooltip_of` (`dvui.tooltip` over the widget's rect), `autofocus` (focus on the first walk;
  `expect focused #name` passes), `tab_index`/`no_tab`, `placeholder`, `password`, `step`, `class`.
  Not yet: `image`, `icon` (phase 15), `on_focus` records (phase 15: the host already tracks the
  focus of every focusable widget in `Node.flags.focused`).
- **Goldens.** The driver keeps the walk's `WidgetData` per node (`Walker.track`, DVUI's
  `Options.data_out`, frame arena). `expect rects FILE`: one line per walked node in document
  order, `n<handle> tag#id x y w h` (the border rect, margins excluded; DVUI's tag rect includes
  the margin); a text node prints its text. `expect styles FILE`: the DVUI theme's main colors,
  then per node the explicit style DVUI got (fill when drawn, text color, border and its color,
  radius, padding, font family/size/weight/style, shadow, the alpha in effect); theme fallbacks
  are not node facts. `BOINK_GOLDEN_WRITE=1` writes the files instead (review the diff).
  `expect restyled N`: nodes whose style facts changed in the last step. A theme switch
  (`theme_of`, one hole) restyles exactly the 4 nodes colored by the theme: the token card, a
  label inheriting its token fg, a button whose `focused:border` is `@primary`, and that button's
  text (DVUI's control text); the first switch also moves the pointer and the focus (host state),
  so the script counts the 2nd and 3rd. Pages: column (border box, Fill, align_self, align,
  min/max, pad_each, spacer), row (5 justify modes, equal + gap, a Fill child, align), flow
  (wrap, gap, center), stack (9 anchors over a Fill child), grid (3 cols + gap, padded last row,
  centered 2 cols), text (inheritance, sizes, weights, italic, built-in and `font_face` families,
  wraps), style (tokens, rgb, border, radius, shadow, opacity, state props, inputs, disabled).
  Checked by hand against the box model: e.g. `#j_evenly` children at 67/174/301 in a 400 row
  (free 252, four 63 spacers), `#grid` columns at 4/138.7/273.3, `#c` of the stack at its center.
- **Negative test.** `checks "..."` arms the exact check lines the next step must report (else the
  usual rule: any check line fails the step). The `bad` page mounts `hover(radius(2))`,
  `opacity(150)`, `pressed(width(Px(3)))`, `font("")`: 4 lines, in prop order.
- Results: `zig build desktop-test-dvui -Ddesktop` at `--opt speed` and `dev`: counter 6 events,
  todos 19, signup 10, lists 21, textsync 10, layout 12 (7 rect goldens, 4 style goldens,
  restyled 4 twice, 4 check lines); goldens stable over 3 runs at each opt; law after every step,
  live 0, tree nodes left 0. `zig build desktop-test-engine`: unit tests (props 2) and 8 runs pass.
  `packages/dvui` and `tests/desktop/check.sh` untouched.
- **For phase 14 (real window).** Set `Walker.track = false` (the default): `data_out` and the
  `seen` map exist only for the goldens. The theme is set by `dvui.themeSet` inside the frame;
  the SDL backend's window may start from another base theme (DVUI's default for the OS scheme):
  `base_theme` is taken at the first walk. Fonts use stb_truetype in the test build; FreeType may
  change glyph metrics and so every text rect: the goldens belong to the testing backend build.
- **For phases 15/16.** Per-window `dvui.Theme` when windows become OS windows (`osWindow` takes
  options with `.theme`); child windows' `font_face`; HiDPI: props are logical pixels, goldens are
  at scale 1 (physical = logical), a scaled run needs its own goldens or a divide by the scale.
  `flow` justify End/Between/Evenly and `grid` cell alignment on x are not supported by DVUI's
  widgets: either a check line or host code. `on_focus`/`on_hover` dispatch for widgets, focus
  styles for checkbox/slider/select in the same frame.

### Compiler workarounds

The Roc compiler bugs this platform hit (nightly-2026-11-18-a520eed), minimized, with upstream-ready
reports in `docs/gpu/roc-compiler-bugs.md` (repros in `tests/desktop/compiler-repros/`, built by no step;
nothing filed yet). Numbers are that file's.

- **Pin moved to nightly-2026-11-15-f25da45 (2026-11-20).** On f25da45 bugs 1 to 5 do not reproduce:
  repros 1, 3, 4 and 5 build, 2 prints the right answer, `mirrors.roc` builds at `--opt=speed` with the
  erasure taken out of `spawn!`, and the web `tasks.roc` builds at `--opt=speed`. Bug 6 and the new bug 8
  still crash. The workarounds below stay (harmless; a later nightly may regress again).
- **Build with `-j1` to see them.** With several worker threads bug 1 crashes in about half of the
  runs only, so a clean build proved nothing. `tests/desktop/check.sh` builds the examples with `-j1`.
- **Bug 1, `lir_gen` SIGSEGV (lambda-set specialization, `--opt=speed`): fixed in `Task.spawn!`.**
  Trigger: a list of closures given to a function that `spawn!`s them (`all!`, `race!`), when that
  call is inside another combinator's child or inside a closure made by `List.map`, and `spawn!` both
  calls the `Io` (`is_scripted!`) and boxes the child for `Host.spawn!`. Not the list at the call site:
  a single `all!`/`race!` over a literal list of different closures always built. Fix: `spawn!` starts
  with `erased = Box.box(child!)` and calls `Box.unbox(erased)(io)` in both modes, so whatever lambda set
  a child has, the code after it sees one erased function. App code stays natural:
  `Task.all!(io, names.map(|n| |c| Task.race!(c, [|d| a!(d, n), |d| b!(d, n)])))`,
  `Task.all!(io, [|c| Task.race!(c, [..]), |_| Ok(x), |c| Task.timeout!(c, 9, ..)])` and a helper that
  takes a list and calls `race!` from mapped closures all build at speed, dev and size; before the fix
  each crashed at speed. Cost: one more small allocation per `spawn!` (it already boxes the run
  closure and the result thunk). The API is unchanged, so fixed-arity `all2!`/`both!` or a builder
  (`Task.all!(io, |sc| [..])`) were not needed.
  Regression: `examples/desktop/mirrors.roc` (a `race!` in each closure of an `all!` over a map, a
  `race!` in a `timeout!`, a `race!` in an `all!` child), built at `--opt=speed` by `desktop-check`;
  with the old `spawn!` it crashes the compiler.
- **Bug 2, a miscompile: `List.map` over a list of capturing closures** (`[|c| c + n].map(|ch| ch(1))`
  hits "a runtime error" at `--opt=speed`). The combinators use `for`; apps should too.
- **Bug 3, `lambda_solve` SIGSEGV** at `--opt=speed`: the web `examples/tasks_l3/app.roc` and
  `tests/e2e/task_logic_test.roc` (phase 1 notes). Minimized to 20 pure lines; not worked around (web).
- **Bugs 4 and 5** are the phase 5 notes' crashes 1 and 2 (`write_reply!` at top level, `await_for`
  calling the host directly), now with repros; 4 is in boxy lowering (`dev`, `size`), not specialization.
- **Bug 6**, the spike's `roc check` SIGSEGV, is compile-time evaluation of a deep recursion with big
  frames in another module; **7**, `roc test` on an `expect` in `platforms/desktop/main.roc`, no longer
  reproduces (an `expect` there passes now).
- `timeout!` stays two `spawn!`s and `first_of!` (no list to build); a `race!`-based one builds now.
- Results: `tests/desktop/check.sh`: 12 examples check clean, every `roc test` passes (`mirrors` 47),
  12 build at `--opt=speed`; all 12 also build at `dev` and `size` (`-j1`).

### Phase 10

- **Files.** `platforms/desktop/host/tasks.zig` (new: owners, anchors, key tables, writes, model/env,
  R9 snapshots, call kinds, the simulation clock, routes, trace), `sched.zig` (generic additions),
  `hosted.zig` (`roc_call`, `roc_write`, `roc_model`, `roc_env`, `roc_start`, `roc_cancel_key` are real),
  `engine/engine.zig` (scheduler API), `script.zig` (five hook lines), `build.zig` (`desktop-test-sched`);
  tests: `tests/desktop/apps/rules.roc`, `tests/desktop/sched/{rules,search,lists,signup}.txt` with
  `.expected` goldens and `run.sh`. 6.5's `ops.zig`/`sim.zig` are one file, `tasks.zig`; `sched.zig`
  stays generic over the glue (its unit tests use fakes).
- **`sched.zig` additions.** `cancel(id)` (flag; a waiting task becomes runnable, its wait and every later
  wait give canceled), wait tokens (`beginWait`/`endWait`/`wakeIf`: a waker of an older wait is stale, so
  a canceled-then-reparked task is never woken twice), a timer min-heap by (deadline, tie) with lazy
  deletion (tie = start order, or splitmix64 of `seed` and start order), `yieldTurn` with a next-turn
  queue, `turn()` under a budget, `spawnDetached` (no parent; released after `on_end`), `callOnMain`.
  4 new unit tests (cancel, budget, seeded ties, callOnMain); `sleep`/`pump` keep their phase-6 API.
- **Engine API** (`Engine(Sink)`): `ACT` (the handler or subscription whose acts run now, with its event
  or "name key"), `on_free(bh)` (called first in `freeBlock`, parents intact), `taskWrite(bh, f)` (apply
  `{ model, env } -> model` through the block's env now, then `refreshAll(.full)` with the block's scope
  path as origin), `modelRef()`, `envOf(bh)`, `taskAnchor(bh)` (nearest item block or the root),
  `kindOf`, `KEEP_BEFORE`/`beforeModel()` (R9). Names avoid the engine's private `write`/`anchorOf`.
- **Writes run on the main stack.** `Host.write!` on a fiber hands the write to the main stack
  (`callOnMain`, two context switches, not a wait) and goes on: the engine refresh never runs on a fiber,
  so a hole that crashes during a task's write cannot leave the engine half refreshed. **Deviation from
  R14:** a crash inside a task's write function (or a hole it triggers) is fatal, not an abandoned task.
- **Owners** as 5.1: the starter's node (`E.ACT` of a subscription) owns a task node's task; the
  handler's block owns `ctx.run!`/`ctx.latest!` tasks (the block that holds the handler, which may be a
  `show` part); a task's `io.run!`/`io.latest!` child gets the starting task's owner; at init the root.
  A freed block cancels every task it owns (`cancel (node gone|block gone)`), drops the key tables of
  that anchor, and snapshots for R9. `tree.task_events` frees are not used (the engine callback is
  synchronous inside the write, which R7 needs); its mounts are read with a cursor (the list still grows;
  the window loop should truncate it once both readers are done).
- **Starters** run on the main stack after the step or turn whose refresh mounted their node (in
  `settle`, before the next turn), never inside a write.
- **R9 snapshots** need the model *before* the write that freed the block (the new model has no such
  item: reading through the old env crashed with "stale each index"). While any live task reads through
  a non-root block (`item_tasks > 0`) the engine keeps a reference to the model before each write
  (`KEEP_BEFORE`), which costs the in-place update (Roc copies the path to the change). The snapshot is
  keyed by the freed block, refcounted by its tasks, dropped with the last one. Tested: a canceled task of
  the removed last row reads its row's name (`ReadAfterCancel("row 3")`).
- **The simulation host is opt-in per script** (`sim [SEED]`; `BOINK_SIM_SEED` overrides). Without it the
  phase-7 recorders stay (`hosted.started`, `expect started`), so the phase-7 and phase-8 scripts are
  unchanged. Tasks that `init!` started before `sim` move to the scheduler, owned by the root.
- **Budget (R13) in the simulation** is 64 units per turn (a resume or an at-once `yield!` is one unit),
  not 8 ms, so traces are deterministic; `sched.budget_ns` (8 ms of wall time) is the real-mode budget.
  `settle` fails after 10,000 turns (a task that never waits for time).
- **Seeds.** `run.sh` compares the whole output with the golden at seed 0, and at seeds 1 to 20 requires
  every step to pass with the same non-trace lines (same-time timers legitimately reorder trace lines:
  `rules.txt` starts two row tasks at the same time on purpose).
- **Brought forward from phase 11 (small, no API decisions):** kind 13 (`when!` parks until the next
  write; woken after every task write and after every driver step, which may be a spurious wake: level
  triggered, harmless; no busy detector), `defer!` (mode 1) with the task body as the only scope: applied
  on the main stack when the task ends (return, cancel, crash), last first, through its block if still
  mounted (`defer dropped (block gone)`), and **from phase 12, simulated only:** kind 1 HTTP from the
  script's `route` lines (status, body, delay; the request's timeout gives status 1; no route gives a
  network error). Kinds 10, 15, 16 answer status 0 "not in this host yet"; kind 11 prints into the trace.
- **Not done (phase 11):** cancel does not cascade (no `spawn!` children yet); `join!` is not a cancel
  point; `roc_spawn`/`join`/`take`/`first`/`scope_open`/`scope_close` are still the fatal stubs, so
  `Task.all!`/`race!`/`timeout!` and `Task.scope!` cannot run yet; no watchdog (R15) and no `max_tasks`;
  crash propagation to ancestors (R14) is the phase-6 abandon of the one task. Real (window) mode is not
  wired: phase 14 enables the scheduler with `sched.clock = now`, `budget_units = 0` and calls
  `tasks` from the frame loop (the `settle` logic without the virtual clock).
- **Task paths** (kind 14 lines, the trace): a task node's "name key" (or "task"), a handler's
  "on <event>", a child's "<parent path> > <key or run>".
- **Every `Ctx` task ends with its identity write** (3.1); in the trace each finished task shows one more
  `write`, and each costs a full refresh. A cheap later fix: the platform's end write could skip the
  host when the reply is the identity (it cannot know), or core could end with no write.
- Results: `zig build desktop-test-sched`: sched unit tests 10 pass (4 new); `rules` (23 events, 18 tasks:
  show-node cancel, `ctx.latest!` restart, `ctx.cancel!`, `io.latest!` sharing the key, `io.run!` child
  outliving its starter, R4, `defer!` on a key cancel, R13 over 4 turns, `when!`, item ownership on
  removal, R7, R9), `search` (9 events: `load` debounce cancel in sleep and in request, 503 into
  `Failed`, `ctx.latest!` + Stop), `lists` (13 task nodes started across filters, `task_of` keys and a
  `show`), `signup` (the `ctx.post!` reply effect as a task, routed) at `--opt speed` and `dev`, golden
  at seed 0 and steps equal at seeds 1 to 20; law after every step and every task turn; 0 live Roc
  allocations, 0 tasks and 0 fiber stacks at exit. `desktop-test-engine`, `desktop-test-fiber` and
  `desktop-smoke` still pass.

### Phase 11

- **Files.** `sched.zig` (scopes, `first`, cancel cascade, crash propagation, watchdog, busy
  detector; 4 new unit tests), `tasks.zig` (children, scopes, defers per scope, R14 logging, R15,
  `when!` wakes, the busy `when!` detector, `max_tasks`/`expect abandoned`), `hosted.zig`
  (`roc_spawn`, `roc_join`, `roc_take`, `roc_first`, `roc_scope_open`, `roc_scope_close` are real;
  every hosted function enters through `enter()`: canary, `in_host`, then the watchdog),
  `guard.zig` (reasons `watchdog`, `child_crashed`), `roc.zig` (`roc_crashed` keeps the message
  for the task layer's log line), `engine/engine.zig` (`taskWriteCompute`/`taskWriteCommit`,
  `epoch`), `script.zig` (the exit check allows the leak of abandoned tasks), `build.zig` (six more
  apps in `desktop-test-sched`). Tests: `tests/desktop/apps/scopes.roc`,
  `tests/desktop/sched/{scopes,crash,mirrors,dashboard,uploads,checks}.txt` with goldens.
  `platforms/desktop/Task.roc` is unchanged (the bug-1 workaround stays).
- **Scopes live in `sched.zig`, generic.** A task has a stack of scopes (the body's made on demand);
  a scope holds its children's ids and its defers (`{ tag: block, f }`). `spawn` adds to the
  innermost scope. Closing a scope (on the task's fiber; the body's after the body returns, before
  the task counts as ended) cancels its children that still run (`cancel (scope end)`), waits for
  each with a **shielded** wait (a cancel of the closing task does not cut it short; the watchdog
  bounds it), releases them (result thunks decref'd), then applies the defers last first on the
  main stack (`callOnMain` → `run_defer`). So the order at a scope end is: children canceled and
  ended, then defers, then the code after `scope!` (or the task's `end`). Phase 10's `Info.defers`
  are gone; a defer of a task body applies before the `end` line (it came after it in phase 10's
  traces).
- **Cancel** cascades bottom-up through every scope (`cancel (parent canceled)` lines come before
  the parent's own). `join` and `first` are cancellation points (wait tokens; the phase-10
  `isJoining` special case is gone). `join` of a child that has already ended gives its end even when
  the waiter is canceled (no wait). `first!` of a canceled waiter gives index 0; `Task.roc`'s
  `all!`/`race!`/`timeout!` then `await!` that child, which gives `Canceled` (or the child's own
  result if it has ended), so no combinator needs a change. A refused or dropped `spawn!` returns id
  0: `await!` gives `Canceled`, `first!` counts it as ended.
- **R8 through the anchor.** A defer remembers its block; at the scope end it is applied through
  that block if mounted, else through the block's anchor (same env), else dropped. So a row task
  whose `show` hid still resets its row (`uploads.txt`: `defer applied` after R7).
- **R14.** `roc_crashed`, a guard hit or a canary hit on a fiber abandons the task (phase 6); with
  `propagate_crash` (set by the desktop host, off for the fiber test platform whose modes 2 to 4
  expect the parent to go on) `ended()` then abandons each ancestor that has not ended
  (`.child_crashed`, `abandoned (a child crashed)`) up to the root task of the tree. Each abandoned
  task's scopes are torn down on the main stack: children that still run are canceled
  (`cancel (parent crashed)`) and detached (released when they end, their own defers apply then),
  defers applied innermost scope first, last first. One stderr line per crash: `[host] task crashed
  [path]: msg (live allocations N)`; the trace has `crashed: msg`. Roots are not restarted; a
  crashed task node stays mounted and inert.
- **Phase 10 deviation 2 fixed for write functions.** The write function of `Host.write!` mode 0 now
  runs on the task's fiber (`E.taskWriteCompute`); only the commit and the refresh run on the main
  stack. A `crash` or a stack overflow in a write function abandons the task (R14), the model stays
  whole (`crash.txt`: `bad_write`). Cost: the function gets the model with one more reference, so
  Roc copies the path to the change instead of updating in place (what `KEEP_BEFORE` already cost
  while item tasks run; the refresh after a write is linear in the view anyway). **Still fatal, as
  R14 says:** a crash in a hole during the refresh that a task write triggers, and a crash in a defer
  (both main stack).
- **R15.** `max_tasks` (10,000; `max_tasks N` in a script) counts live tasks, children included; a
  refused `start!` is logged and dropped, a refused `spawn!` returns 0. Watchdog: a canceled task is
  abandoned (`abandoned (watchdog)`, no propagation, its defers apply) after 100 more waits that gave
  `Canceled` at once, or, counted at hosted-function entries, after 1,000 more host calls in the
  simulation (`budget_units`) or 100 ms of wall time in the real mode. **Busy detector:** a task that
  makes 100,000 host calls (simulation; `busy_ns` in the real mode, off until phase 14 sets it)
  without a wait is canceled (`cancel (watchdog: runs without a wait)`), then the watchdog applies.
  **Limit:** pure Roc code that calls no host function and allocates nothing (`while True {}`)
  cannot be stopped on one Roc thread without preemption (a SIGALRM rewrite of the context, as the
  guard does, would work but is not done). The settle limit (10,000 turns) still catches a task that
  yields forever in a test.
- **`when!` (R10).** Parked tasks wake only after a model write (the engine's `epoch` moved: a
  handler, a task write, a defer), not after every driver step, and not after a task node's starter
  (its refresh writes nothing). The phase-10 goldens lost their spurious `when: park` lines. The busy
  `when!` detector: a task that writes and then yields into the next turn 100 turns in a row, with no
  other wait, gets one trace line and one stderr line naming it. Repeated canceled waits of a task
  that swallows `Canceled` are traced once, not each time.
- **Not done.** WebSocket kinds are not simulated (phase 13 owns `ws.zig`; `ticker.roc`/`chat.roc`
  have no scheduler scripts yet, and a scope's connections are not tracked yet: `Scope` has no
  `conns`). The per-task identity write of `Ctx` tasks stays (each finished `ctx.run!` task still
  shows one more `write` and a full refresh): the host cannot tell an identity reply from its box,
  and skipping it needs a core change (the `Io` task's end could skip `Ctx` reply plumbing).
  `Task.all!`'s defensive `Err(_) => $left = []` arm (an out-of-range `first!` index) would give
  `Ok` of a partial list; the host never returns such an index.
- **Results.** `zig build desktop-test-sched`: `sched.zig` unit tests 14 pass (4 new: scope close
  cancels, waits and runs defers last first; `first` and cancellation points; R14 propagation with
  a bystander tree; the R15 watchdog), then 10 scripts at `--opt speed` and `dev`, golden trace at
  seed 0 and steps equal at seeds 1 to 20: `rules`, `search`, `lists`, `signup` (phase 10; only
  `rules.expected` changed: fewer `when: park`, defers before `end`), `scopes` (spawn/await twice,
  an unawaited child canceled at the body's end with its defer, `Task.scope!` with a defer and a
  child, `all!` in order and with a first error that cancels siblings, `race!`, `timeout!` both
  ways, a key cancel that cascades over three levels with every defer, `max_tasks 3`), `crash`
  (a `crash` in a child: root abandoned, sibling canceled, both defers, a bystander tree goes on;
  a `crash` in a write function; a stack overflow; the watchdog on a task that swallows `Canceled`
  and on one that never waits; a crash in one `each` row: the others finish, its defer turns it
  `stopped`; the app works after each), `mirrors` (nested `all!`/`race!`/`timeout!`, the loser
  canceled in its sleep or its request, a timeout, Reload mid-load cancels the whole tree),
  `dashboard` (partial results per panel, 503, not a number, no route, a timeout, the total, Reload
  mid-round), `uploads` (3 slots by `when!`, promotion, a failed part, Cancel all, Retry), `checks`
  (a check canceled by typing, submit waits for the checks with `when!`, the defer resets submit). 0
  live allocations, 0 tasks and 0 fiber stacks at exit, except `crash`, which allows the logged leak
  of its 7 abandoned tasks (0 tasks and 0 stacks still required). `desktop-test-engine`,
  `desktop-test-fiber` (modes 1 to 7 PASS), `desktop-smoke` and `tests/desktop/check.sh` (12
  examples check, test and build at speed) pass.

### Phase 12

- **Files.** `tasks.zig` (real mode: `enableReal`, `realTurn`, `idle`, `drain`, `Pending` waits,
  kinds 1, 10, 11, 14, 15, 16 and 5 on the real host, `shutdown` per R17, `Args`), `hosted.zig`
  (`roc_call` hands its arguments over as `tasks.Args`), `main.zig` (`--run`, the headless real
  runner, with the exit check), `script.zig` (`until MS expect ...`), `build.zig`
  (`desktop-test-real`), `tests/desktop/net/servers.py` (`--routes FILE`), new
  `tests/desktop/real/` (`run.sh`, `routes.json`, scripts, goldens) and
  `tests/desktop/apps/tool.roc`. No Roc platform, core or example file changed: every `Ctx` reply
  effect (HTTP, timers, debounce, digest) and every `Await` kind already were tasks over kinds 1, 2,
  5 and 16 (phase 10), so they run on the real host unchanged (`signup.txt`: `ctx.post!` against
  the server). The net layer (`completion.zig`, `http.zig`, `stdio.zig`) is used as is.
- **No `completions.zig`/`loop.zig`.** The queue and waker are `completion.zig`'s; the loop is
  `tasks.realTurn` (start mounted task nodes; wait on the eventfd for at most the next timer, not
  at all while a task is runnable or yielded; drain; `sched.turn()` under the 8 ms budget; the law
  when asked). Phase 14 calls the same pieces from the window loop and swaps the waker for
  `dvui.refresh` (`real.queue.waker`).
- **Waits.** A waiting kind takes the token of `sched.beginWait`, registers `Pending{kind, op,
  seq}` under the task id (at most one wait per task), submits, then `endWait`. `drain` gives a
  completion to the pending wait whose task and token match and `wakeIf`s it; anything else is
  dropped (`stale`). A canceled wait cancels its HTTP op (`Http.cancel`) and drops a completion
  that had already arrived. `onEnd` removes the pending wait of a task abandoned while waiting
  (R14 propagation can abandon a parked ancestor). Counters `applied`/`stale`/`misuse` (a
  completion for a wait that was not current: 0 in every run).
- **Arguments are released before a wait** (`tasks.Args.release`): kinds 1 (after `submit`
  copied the request), 2, 3, 10, 13 and the simulated kind 1; so a task abandoned in a wait leaks
  no Roc memory of that call. `roc_call` releases on return for the other kinds.
- **stdin** (kind 10): `stdio.readLine` keeps one waiter; the host gives it a sentinel (task 0),
  and its `ready` completion wakes every task waiting for a line, which asks again. Status 0 is
  the end of input. A canceled read loses nothing (the line stays queued). In the simulation kind
  10 answers end of input (no stdin there).
- **stdout/stderr** (kind 11, also off a task: a handler's `say!` log) go to `stdio.print`; a
  canceled task's prints are dropped (R6). Kind 14 (R12) writes `task failed [path]: <err>` through
  the same queue, so it keeps its order with the app's lines. R16's "warning above 16 MiB" is not
  done (`stdio` does not count queued bytes).
- **Exit (R17).** Kind 15 records the code (first wins) and cancels every task, the caller too
  (its later prints are dropped). `shutdown` (also at the end of a script) cancels what is left,
  runs `realTurn` until no task is live or 2 s passed (defers apply), then `stdio.deinit` (flush,
  2 s limit), `Http.deinit` (in-flight requests canceled, threads joined), drops queued
  completions. The simulation records kind 15 the same way (`exit N` in the trace) and goes on.
- **The headless runner** (`<app> --run [args...]`): mount, `enableReal`, `realTurn` until
  `exit!` or **idle** (no runnable or yielded task, no timer, no IO wait, no queued completion, no
  task node to start), then R17, exit code = the `exit!` code or 0. Idle is a deviation that only a
  headless run has: a window waits for the user there, and a task parked in `when!` with nobody
  to write is canceled at exit. `stdio.roc` (no `exit!`) therefore ends at the end of its input.
  `BOINK_CHECK=1`: the law after every turn and the exit check line (0 live allocations unless a
  task was abandoned, 0 tasks and stacks, 0 tree nodes, 1 thread, the fds of the start, 0
  misused completions; else exit code 70). `BOINK_TRACE=1`: the task trace on stderr with wall
  times. Pool threads end a little after `Http.deinit` returns (seen with HTTPS: 2 threads right
  after, 1 a moment later), so the check waits up to 3 s for the thread count.
- **Real-mode settings:** `clock` = `sched.now` (monotonic), `budget_units` 0 (R13 in time, 8 ms),
  `watch_ns` 100 ms (R15), `busy_ns` 5 s (`REAL_BUSY_NS`: a task that runs 5 s without a wait is
  canceled; then the watchdog); kind 5 is `CLOCK_REALTIME` in ms. When `when!` wakes: after
  every applied write and defer (`afterWrite`), and after a driver step that moved the epoch.
- **Scripts on the real host:** `real` instead of `sim`; `wait MS` runs the loop for MS ms;
  `until MS expect ...` tries the expectation every 10 ms (also `expect running N`) and fails as
  `expect` after MS ms. After each step the host runs turns until no task is runnable now (no
  waiting for IO). `route`/`advance`/`expect now` are simulation-only. The trace is not written to
  the output in real mode (wall times are not golden), so real scripts have no `.expected`:
  every step must pass, the law after every step and turn, 0 live at the end.
- **`servers.py --routes FILE`**: routes by "METHOD target" (exact, then without the query, then
  the longest `*` prefix); a delayed answer notices a client that left and counts it in `/stats`
  (as `/slow`). The default routes are unchanged, so `desktop-test-net` is unaffected.
- **Results.** `zig build desktop-test-real` (8 Roc builds at `--opt=speed`, one host object,
  ReleaseSafe; about 13 s of tests), 3 runs in a row all pass:
  `stdio --run` (5 lines incl. UTF-8, an empty line, a tab, a last line without `\n`) equals the
  golden in 16 ms; `lines --run` (13 URLs, more than the window of 8: plain and HTTPS with
  `BOINK_CA_FILE`, 200/503/404, a refused connection, two 400 ms requests) prints in input order,
  `exit!(0)`, 830 ms, 14 completions applied; `lines` with empty input exits 0; `tool --run`
  (stdin 300 ms late while a ticker sleeps in 20 ms steps, digest SHA-256, clock, `exit!(3)` with
  three tasks running, a task error line) exits 3 in 320 ms with the line after `exit!` dropped;
  `dashboard` (partial results per panel, 503, not a number, 404, asia past its 5 s timeout, the
  total, Reload mid-round): the server saw exactly 3 aborted requests (timeout, Reload, exit);
  `search` (debounce with real sleeps, a 503, `ctx.latest!` + Stop); `uploads` (3 slots, a 500,
  Cancel all in a request: 1 abort, Retry); `checks` (a check canceled in its request: 1 abort,
  submit waiting with `when!`, the POST); `signup` (`ctx.post!` reply). Every `--run` ends with
  live 0, tasks 0, threads 1, fds as at the start, 0 stale, 0 misused. Unchanged and green:
  `desktop-test-sched` (all goldens at seeds 0 to 20, both opts), `desktop-test-engine`,
  `desktop-test-net`, `desktop-test-dvui -Ddesktop`, `desktop-test-fiber`, `desktop-smoke`,
  `tests/desktop/check.sh`.
- **Open.** R16's 16 MiB warning; `BOINK_TASKS_ON_MAIN`; HTTP request bodies are copied twice (Roc
  list to the `submit` arena). The busy detector cannot stop pure Roc code that calls nothing
  (phase 11). The headless runner has no window, so `Dvui` widgets are not drawn (`--run` is for
  tool mode and tests; phase 14 runs the same loop under the window).
- **For phase 13 (WebSockets):** add a `Pending` kind `.ws` with the connection id; `ws.zig`'s
  receive-type waits post `ready` (as stdin does): on `ready`, call `receive` again. Map
  `Fail.status()`/`connect_status` to the kinds 20 to 28 answers in `roc_ws` (which must take the
  same `Args`-style release before it waits), give `sched.Scope` a list of connections (released
  with 1001 at scope end, R6 cascade), and stop the IO threads in `stopIo` before `Http.deinit`.
  `ws.zig` needs the `tls_records` module in the host object (the host imports `completion.zig`,
  `http.zig`, `stdio.zig` directly, not `net.zig`, to avoid that import until then). Add a
  `ws` server (servers.py `ws`) to `tests/desktop/real/run.sh` for chat and ticker scripts.
- **For phase 14 (window loop):** use `tasks.enableReal`, `tasks.realTurn`'s parts (start
  mounted, drain, `sched.turn`) and `tasks.shutdown`; replace the eventfd wait with SDL's
  `waitEventTimeout` (timeout = 0 when runnable/yielded or the tree is dirty, else min(next timer,
  DVUI's wait time)) and set `real.queue.waker` to `dvui.refresh` (both need a small public API in `tasks.zig`); wake `when!` (private `afterWrite`) when a
  handler moved the epoch (as `afterEvent` does); do not end on `idle` (close the window ends:
  `exit` code 0). The law per turn stays debug-only (`setCheckLaw`).

### Phase 13

- **Files.** `tasks.zig` (a "WebSockets" section at the end: `wsCall` for kinds 20 to 28 on
  both hosts, the scripted peer of the simulation, `releaseConn`; small hooks: `Pending`
  kinds `.ws_connect`/`.ws_receive`, `stopWs` first in `stopIo`, the abort of a connect
  whose wait was canceled or whose task went, `expect conns` in `until`), `sched.zig`
  (`Scope.conns`, `addConn`, the `release_conn` hook; 1 new unit test), `hosted.zig`
  (`roc_ws` is real), `script.zig` (after a `real` script: threads back to 1 and the fds of
  the start, up to 3 s, else the run fails), `main.zig` (`countDir` is `pub`), `build.zig`
  (`addTls`: every host module imports `tls_records`; chat and ticker in
  `desktop-test-sched`; chat, ticker and `wsprobe` in `desktop-test-real`),
  `tests/desktop/net/servers.py` (ws mode with `--routes`: plain HTTP routes on the ws port,
  scripted peers, `/wsstats`), `examples/desktop/chat.roc` (see below). Tests:
  `tests/desktop/sched/{chat,ticker}.txt` + goldens, `tests/desktop/real/{chat,ticker}.txt`,
  `ws_routes.json`, `wsprobe.expected`, `tests/desktop/apps/wsprobe.roc`. `ws.zig`,
  `transport.zig`, `tls-records` and `WebSocket.roc` are used unchanged.
- **Ownership.** A connect that succeeds adds the connection to the innermost scope of the
  running task (`sched.addConn`). Closing a scope releases its connections (last first)
  **after its children have ended and before its defers**, so a helper child that sends
  is gone before the Close, and a defer sees the socket closed. A canceled task's scopes
  close as it unwinds (R6); an abandoned task's teardown (`dropScopes`, R14) releases them
  on the main stack; `destroy` releases leftovers. Release is `ws.release` (Close 1001, or an
  abort while connecting); a connection the peer already closed is only freed. A
  `receive!` parked on that handle in another task (a handle kept in the model) is woken
  and gets `Closed { 1001, by: Us }` (the stale-handle answer) instead of waiting forever.
- **Waits.** Connect (kind 20) is a completion wait (`Pending.ws_connect`, the connection
  id in `op`); a canceled connect releases (aborts) the connection and drops its late
  completion. Receive (23, 24) is a receive-type wait as stdin: `ws.receive` with the
  task's wait token; on `.wait` the task parks under `Pending.ws_receive`; the `ready`
  completion wakes it and it asks again, so a canceled receive loses nothing (the message
  stays in `ws.zig`'s inbox; `cancelReceive` drops the waiter). `receive_within!` adds a
  timer to the same wait token; when it fires and nothing is queued, status 7. The bytes
  of `Host.ws!` are released before any wait (`tasks.Args` with an empty text). Connect
  and receive on the main stack are fatal ("WebSocket.receive! waits: call it in a task",
  R2); send, close, ping, pong and buffered amount work from handlers (chat's `send!` in a
  handler). Status mapping: `ws.Fail.status()` and `connect_status` as 5.3; closed gives
  `num` code, `text` reason, `body [clean, by]`.
- **Exit (R17).** `stopIo` stops the WebSocket IO threads first (`Ws.deinit`: release
  every connection, join each thread, bounded by the 5 s closing handshake), then stdio and
  HTTP (the WebSocket layer uses the HTTP client's `Io` and CA bundle; `wsClient` starts
  HTTP first). Connections normally are already released by then: `shutdown` cancels every
  task and their scopes close.
- **Simulation.** A scripted peer, one URL at a time (lines in `tasks.zig`'s section
  comment): `ws URL accept [MS]` / `refuse "why" [MS]` / `fail "why" [MS]` answer connects
  (each connect takes the next rule; the last one stays until a new rule for that URL
  comes), `ws URL send "text"`, `close CODE "reason"`, `drop` act on the newest open
  connection to URL; `expect sent URL "text" | close CODE | none` checks what the app sent
  (in order, per URL); `expect conns N` counts connections opened and not released (both
  hosts). Semantics follow the real host: messages stay queued for the next `receive!`
  (canceled receives lose nothing), a peer close is delivered after the queued messages as
  `Closed { by: Peer, clean: True }`, a drop as `Closed { 1006, by: Transport, clean: False }`,
  a scope end records `close 1001`. **Deviation:** the peer echoes our Close at once, so
  after `close!` a send gives `Closed` (the real host gives `Closing` until the echo
  arrives); ping, pong and buffered amount (always 0) are not recorded. Connect rules must
  come before `sim` when the task nodes connect at mount (as `route` lines for requests at
  time 0).
- **`examples/desktop/chat.roc` changed** (the only Roc change): `keep_open!` opened the
  connection in the task body's scope, so every reconnect left one more closed-but-held
  connection in that scope until the task ended (a slow leak per reconnect, and `expect
  conns` grew). It now opens each connection in its own `Task.scope!` (5.4's pattern, as
  the ticker does): the connection, and whatever `session!` spawns, end with it.
- **Real-mode servers.** `servers.py ws PORTFILE [CERT KEY] --routes ws_routes.json` serves
  both: a request without `Upgrade: websocket` gets its HTTP route (one request per
  connection; the chat history and the ticker snapshots), and `"WS /path"` routes script a
  peer (`refuse_first`, `reply` by text with `*`, `close` once per process); `/wsstats`
  lists the Close codes the clients sent (recorded for the plain echo path too). The
  default net tests are unaffected (no `--routes`).
- **TSan.** `-Ddesktop-tsan` (ws.zig's IO threads, `desktop-test-net`) passes with 0
  warnings. A ThreadSanitizer build of the whole host (fibers on mmap'd stacks, our own
  SIGSEGV handler) crashes at start-up (`SIGSEGV at 0x50000 ... not in a task's stack
  guard`): TSan does not support our unannotated fiber switches. The real WS tests are not
  run under TSan; the thread boundary they cross (`completion.Queue`, `ws.zig`'s locked
  queues) is the one the net TSan run covers.
- **Results.** `zig build desktop-test-sched`: `sched.zig` 15 unit tests (1 new: a scope
  releases its connections after its children, before its defers, also on cancel), 12
  scripts at `--opt speed` and `dev`, golden at seed 0 and steps equal at seeds 1 to 20; new
  `chat` (two sockets and the history at once, a live message before the history, typing
  timers restarted by `io.latest!`, our typing state, handler sends, the heartbeat child,
  peer close then reconnect after 0.5 s, a transport drop then two refusals with backoff
  0.5/1/2 s, the heartbeat of the new connection only) and `ticker` (three feeds, a refusal
  and reconnect, a live update winning over the snapshot, add and remove a symbol: sub and
  unsub per connection by `when!`, a row off: `close 1001` and the defer, on again: new
  subscriptions, a peer close: reconnect and resubscribe). `zig build desktop-test-real`
  (3 runs in a row, all pass): `chat` and `ticker` scripts over `ws://` and `wss://`
  (history and snapshots over HTTP(S) on the same server, a server close and the
  reconnect, coinbase refused twice, kraken off and on, binance's server closing once);
  `wsprobe --run` over both (protocol, text and binary echo, `receive_within!` timing out,
  a receive canceled by `Task.timeout!` and the next one getting the echo, buffered 0,
  ping/pong, `ControlTooLong(126)`, `InvalidClose` for 1005, our `close!(1000)` then
  `Closed { by: Us }` for receive and send, `TooLarge(11)` with `max_message: 10`,
  `Refused("HTTP 403 Forbidden")`, a scope-owned connection); the server's `/wsstats`
  equals exactly: 1001 from kraken off, from wsprobe's two scope ends and from the 5
  sockets at the exits, wsprobe's 1000, nothing from the sockets it closed itself. Every
  run: live 0, tasks 0, stacks 0, threads 1, fds as at the start, 0 stale, 0 misused.
  Unchanged and green: `desktop-test-engine`, `desktop-test-net` (and `-Ddesktop-tsan`, 0
  warnings), `desktop-test-dvui -Ddesktop`, `desktop-test-fiber`, `desktop-smoke`,
  `tests/desktop/check.sh`.
- **Open.** The 70,000-byte message, Ping-while-Roc-computes and 3-connections-plus-5-HTTP
  checks of the phase-13 plan run at the `ws.zig` level (`desktop-test-net`), not through
  Roc apps. No simulated `max_message` overflow from the peer (1009). `buffered_amount!`
  in the simulation is always 0, so backpressure is only exercised in `desktop-test-net`.
  `chat.roc` keeps the handle in the model for handler sends (5.4 prefers a socket task);
  after a reconnect the model holds the new handle, the old one answers `Closed`.
- **For phase 14:** the window loop must call `tasks.shutdown` (it stops the WebSocket
  threads); the WebSocket completions use the same queue and waker, nothing else to wire.

### Phase 14

- **Files.** New `platforms/desktop/host/loop.zig` (the window loop 6.3, video choice, the
  scripted input driver, screenshots); `main_dvui.zig` (one root for both DVUI hosts:
  `has_window` when built on the SDL3 backend, `loop` then imported); `main.zig` (`run` hands
  `<app> [args]` to `root.loop.run` when the root has a window, 3 lines); `script.zig`
  (`use_dvui` only on DVUI's testing backend, 1 line: the window host runs `--script` on the
  engine alone); `tasks.zig` (additive: `setWaker`, `waitBound`, `afterHandlers`, and the
  queue takes the window waker in `enableReal`); `walk.zig` (`buildTheme` derives controls, see
  below); `build.zig` (`addDesktopWindow`: steps `desktop-run`, `desktop-test-window`); new
  `tests/desktop/window/` (`run.sh`, input files, `.dispatch` goldens).
- **Build.** `zig build desktop-run -Ddesktop -Dapp=examples/desktop/todos.roc [-- args]`
  builds the app (`--opt=speed`), links it, installs `zig-out/desktop/<name>` and runs it.
  The host is `main_dvui.zig` + DVUI (`backend = .sdl3`, `freetype = false`, tree-sitter,
  tiny-file-dialogs and accesskit off) compiled once as a static library, as the testing
  build; each app is linked with `zig cc host.a app.a libSDL3.a -lm -ldl -lpthread`. A Zig
  static library does not take in the static libraries its modules link, so `build.zig`
  takes SDL3's compile step from the `link_objects` of DVUI's `sdl3` module. Fonts:
  stb_truetype in the window too (one font engine for goldens and windows; FreeType stays
  possible later). Binary about 39 MB (ReleaseSafe, SDL3 included).
- **No `loop.zig` in tasks.** The loop calls `tasks.realTurn(0)` (start mounted task nodes,
  drain completions, one budgeted `sched.turn`, the law when checking), repeated while tasks
  stay runnable, at most 16 ms between frames. `tasks.waitBound()` is the tasks' bound on the
  wait (0 when runnable/yielded, a completion queued or a task node waiting for its
  starter; else the next timer; null). `tasks.afterHandlers()` after a frame's dispatch:
  wake `when!` when the epoch moved, start the mounted task nodes (no settle: the tasks run in
  the next turn under the budget). The waker is set with `tasks.setWaker` before
  `enableReal`, so no IO thread ever sees the eventfd waker swapped: it is
  `dvui.refresh(&win)` (pushes an SDL user event, thread-safe).
- **The turn.** pump (tasks) → a frame only on demand (an event ended the wait, the tree is
  dirty, DVUI's own deadline passed, or the input driver has an action) → wait for
  `min(DVUI's deadline, waitBound, the input driver's)`. A timer that wakes a task that
  writes nothing draws nothing. Each frame: `beginWait`/`begin`, `addAllEvents`, the theme's
  window fill (DVUI's window draws no background and the SDL backend clears to transparent
  black), the walk (`Walker.track` false), `dispatchQueued`, `afterHandlers`, the law and
  checks when checking, a `dvui.refresh` when records ran or the tree is dirty, the window
  title when the first window's `title` changed (6.13), `end`.
- **Deviation: no vsync, `max_fps = 60`.** With vsync an occluded XWayland window was
  throttled to one present per second, and the present blocks the one thread that also runs
  the tasks: canceled dashboard tasks resumed only 1 s later and the watchdog (R15, 100 ms)
  abandoned them (live 7 at exit). Presents now never block; DVUI's `max_fps` spaces frames
  that ask for frames back to back (hover fades, a held key).
- **Deviation: unbounded waits count as interrupted.** DVUI's SDL `waitEventTimeout` returns
  false after `SDL_WaitEvent(null)` (no timeout) although only an event ends it: the loop
  then never drew the event's frame and spun at 100 % CPU with the event queued (seen at the
  close). `SDL_HasEvents` after the wait stalled at times; the loop treats an unbounded wait as
  ended by an event.
- **Close and exit (R17).** A window close (or SIGTERM: SDL turns it into a quit event) sets
  DVUI's `open_flag`; the loop ends with code 0. `io.exit!(code)` ends it with the code. Then
  `tasks.shutdown` (the window still exists, so wakers from IO threads stay valid), engine and
  tasks torn down, then walker, DVUI window, SDL. `BOINK_CHECK=1` prints the exit check line
  (live Roc allocations, tasks, tree nodes, misused completions, check failures; 70 when it
  fails). Thread and fd counts are not checked in the window (SDL keeps its own).
- **Video (6.13).** On Wayland the libdecor GTK plugin still aborts here
  (`GLib-GIO-ERROR ... 'antialiasing'`, exit 134, checked with `LIBDECOR_PLUGIN_DIR` at the
  system plugin directory). This machine has no cairo plugin any more (the package is gone,
  `.tmp/poc/cairo-only` dangles; building it needs cairo/pango headers, absent). So the host:
  keeps `SDL_VIDEO_DRIVER` and `LIBDECOR_PLUGIN_DIR` when the user set them; else uses a
  cairo-only plugin directory (`BOINK_LIBDECOR_DIR`, or `libdecor/` next to the binary) when
  there is one; else X11 through XWayland when `DISPLAY` is set; else Wayland with
  `SDL_VIDEO_WAYLAND_ALLOW_LIBDECOR=0`. `BOINK_VIDEO=x11|wayland` forces one; `BOINK_VIDEO=wayland`
  without a cairo plugin gives an undecorated window on GNOME (no xdg-decoration there).
  (Superseded: "Desktop: Wayland decorations" below. The abort came from the VS Code snap's
  environment, not from GNOME; Wayland is now the default, with decorations on GNOME.)
- **Scripted input** (`<app> --input FILE [args]`, implies `BOINK_CHECK=1`): the loop runs the
  file's lines between real frames. Events go in through DVUI's event API (the path the SDL
  backend's events take) at the center of the node's tag rect from the last frame; an event
  step waits until the loop is quiet (the last frame did not ask for another, no task
  runnable, tree clean) and must make its node dispatch the event. An action whose widget is
  not visible yet (the first frames before the window maps) is retried each frame until a
  5 s deadline (1 retry per run, seen in every run). Lines: `click`, `toggle`, `type`,
  `submit`, `key`, `write`, `focus`, `expect` (text, attr, checked, count, texts, law,
  dispatched, title, running, conns, abandoned), `until MS expect`, `wait MS`,
  `idle MS [MAX_CPU_MS]` (CPU over MS from `/proc/self/stat` utime+stime and getrusage, default
  limit 2 %), `screenshot "PATH"` (SDL render readback after `endRendering`, PNG via DVUI's
  encoder), `close` (an `SDL_EVENT_WINDOW_CLOSE_REQUESTED` for the window, as a WM sends it).
  Debug env: `BOINK_LOG_DISPATCH=1` (records on stderr), `BOINK_TRACE_LOOP=1` (each turn and wait).
- **Theme fix (walk.zig).** A window `surface` that flips the base theme's darkness without
  `control` tokens kept the base's light controls under light text (todos' dark theme: the
  "x" and "Theme" labels were invisible). `buildTheme` now derives `control` (15 % from
  surface to text) and `control_text` (text) in that case only; the layout goldens are
  unchanged (their dark theme sets both tokens).
- **Results.** `zig build desktop-test-window -Ddesktop` (3 Roc builds at `--opt=speed`, one
  host library; about 20 s of runs), all passed: counter (X11) 7 events, 26 frames; todos
  (X11) 19 events (the steps of `tests/desktop/scripts/todos.txt`: adds, toggles, keyed
  removes, the theme switch, the window title following the model), 104 frames; dashboard
  (X11) against the local server: 5 requests at once, each panel drawn when its completion
  wakes the window, asia's 5 s timeout, the total, Reload twice, the close cancels the last
  round: the server saw exactly 3 aborted requests; 12 completions applied, 3 stale, 0
  misused; counter on Wayland (libdecor off) 3 events. Each: the dispatch log equals
  `<app>.dispatch`, `expect dispatched` lines as in the headless scripts, the law after every
  turn and handler, exit code 0 by a window close, live 0, tasks 0, tree nodes 0, 0 tasks
  abandoned. Idle (in-process): counter 3 s 0.19 ms CPU, 0 frames, 1 wakeup; todos 3 s (caret
  in the entry) 0.09 ms, 0 frames; dashboard 1.5 s with four requests in flight and a 5 s
  timer 0.13 ms, 0 frames; 3 s after the round (keep-alive connections open) 0.22 ms;
  Wayland 2 s 0.09 ms; all 0 ticks in `/proc/self/stat`. From outside: an idle counter window,
  `/proc/<pid>/stat` utime+stime 8 → 8 ticks over 5 s; SIGTERM then closed it with code 0.
  Unchanged and green: `desktop-test-dvui -Ddesktop`, `desktop-test-engine`,
  `desktop-test-real` (with phase 13's WebSocket parts).
- **Screenshots** (`.tmp/screens/`): counter (`-2` bold between the `-`, focused, and `+`
  buttons, row centered, light gray window); todos light (entry with placeholder and caret,
  Theme button, two rows with checkbox, title and `x`, `1 left` in muted gray) and dark (same
  on the dark surface, controls readable after the theme fix); dashboard (Reload, the five
  panel lines with 12 / 503 / timed out / not a number / 404, `total: 12 visits`).
- **Not done / open.** The root `column` of the examples is content-sized (no `Fill`), so a
  window's free area is the theme's window fill, not the column's `bg` (an app choice, as in
  HTML). Main-window `on_close` and child OS windows are phase 16. A write from a fiber is
  drawn in the same loop iteration by construction (dirty tree → frame); no separate test
  counts frames for it. The idle run "with an open socket" uses HTTP keep-alive, not a
  WebSocket app (chat/ticker in a window need the ws server in `run.sh`: next). HiDPI (scale
  1 here) and the cairo plugin bundle (needs cairo/pango headers at build time) are open.

### Batch 1: core (improve-A)

Items 1 to 4 of `docs/gpu/improve-A-model.md` (sections 1, 2, 4.3 (1, 2) and 6.3), on nightly
f25da45. Decisions and deviations:

- **F1: positional take and put.** An effectful (`With`) item handler reads its item in place
  and writes it back with `update_at` (`Lift.item_read`, `item_write`) in `each`, `each_sel`
  and `each_with`; `item_take`, `item_put` and `swap_at` are gone. The list keeps its length
  and order through the lens, so any lawful lens round-trips. `tests/desktop/apps/lists.roc`'s
  20-line positional setter is now a 4-line by-key setter (put the visible items back by
  key, drop the visible keys that are gone). Regression tests: a pure core expect
  (`Lift.roc`: the old positional setter round-trips under `item_write`) and the end of
  `tests/desktop/scripts/lists.txt` (filter "active" with a hidden item after the last
  visible one, fire that item's task starter, back to "all": the order is kept). On the HEAD
  core that script gives `a|b|e|d|` (checked). A TestHost expect is not possible: `With`
  handlers only run through `fire_on_with!`, which an `expect` cannot call.
- **F1 cost, larger than the doc says.** The doc expected "one shallow item copy" for an
  effectful item handler that changes its item. In fact the handler's item is shared with
  the list, so every part it writes is copied: `examples/copies_l3/app.roc`'s `ctx` handler bumps a
  50,000-number list inside the item and now copies that list (400 KB) where it was in
  place. `tests/e2e/copies_test.roc` now wants exactly one list copied for `ItemCtx` and
  `SelItemCtx` (`one_copy!`, 400 to 600 KB). No protocol keeps the item unique and also
  round-trips filtered lenses: removing the item from the list is a length-changing write
  through the lens, which a stateless filtered setter cannot undo (the doc's 4.1). Effectful
  item handlers that start tasks return the item unchanged and copy nothing; an app that
  writes a big part of an item from a `Ctx` handler should write it from the task (`io.write!`)
  or a reply instead.
- **Lens laws** are in `packages/core/Lens.roc`'s doc and in signals 4.7 (new table), with
  the F1 note. `Lens.filtered`, `find`, `case`, `put`, `lawful` (P2) are not in this batch.
- **Gates.** `View.Gate(Out.Diff(s), View(s))`, `Lift.each_eq`, `Lift.focus_eq`; `Dvui.each` and
  `Dvui.focus` are gated (`where [a.is_eq ...]`), `Dvui.each_any`/`focus_any` are the ungated
  ones; `Html.each_eq`/`focus_eq` are opt-in, `Html.each`/`focus` unchanged.
  - **Deviation: the gate's box is not an op field.** The doc puts `diff` in every
    `Template.Op`. Measured at `--opt=size`, that field cost every web app 0.25 to 0.5 KB more
    than the alternative, so `Template` is now `{ ops, gates }`: a gate is op 9 with `n` 2 + its
    number in `gates` (`Template.gates_of`), and `Template.Op` keeps its layout (and its glue
    name `__AnonStruct_abc85d7b07eebe63`). The compilers take the gates list
    (`Compiler.compile(gpa, ops, gates, ...)`).
  - Compiler: a gate before an `each` makes that each slot `gated` (no slot of its own); a
    gate before any other node is a `SLOT_GATE` (6) with one `.part` child block, as
    a keyed scope (op 7 `n` 0, `focus_keyed`'s until W6) had a `.keyed` one (gone since C1).
  - Host rule, the same in `platforms/web/host/host.zig` and the engine fork: when a
    template has a gate (`HAS_GATE`, set at compile time, also for switch branches compiled
    later), a full write (handler, reply, task write) keeps the model before it (`BEFORE`; the
    engine reuses its R9 snapshot and `taskWriteCommit` keeps the old model it already has). A
    gated each first calls the gate with no map: `[]` means equal, no keys call. Otherwise the
    reconcile runs; after a write from outside the list's items the gate is called again with
    the old index of each new key and a kept item refreshes only when its bit is set. After an
    item write (`hot`) only the hot item refreshes, as before (no second call). A gated part
    refreshes only when its gate is not `[]`. A kept item whose index changed in this refresh is
    marked `moved`; gates inside it do not apply (`GATE_OFF`). Quiet and shape writes and writes
    without a fresh snapshot keep today's rules. The web host drops `BEFORE` right after the
    refresh, before the capture check (a held old model would look like a capture).
  - Debug check: a gate skip marks the block (`skipped`) and sets `DBG_SKIP`, so `verify` runs;
    a stale hole in a skipped block is told as `broken promise: gate: ...` with the F2 hint.
  - TestHost applies the same rule in pure Roc (`LGate`, `Gating(s)`, the map and the moved
    rule); gate calls are not counted in `evals`, as the hosts do not count them in
    `STAT_CALLS`.
  - **F2** (`0.0 == -0.0`): documented in `Lift.each_eq`, `Html.each_eq`, `Dvui.each` and signals
    4.7; an expect in `tests/unit/TestHostTests.roc` pins it (the gated each breaks the render
    law, the ungated one does not), and the check host names it.
  - Glue: `drop_diff_for_host` (`roc_drop_diff`, not called) makes the glue emit
    `Template.Pair` (`__AnonStruct_e035cbf1eb8ca6c7`), as `roc_drop_hole` does for
    `Template.Call`. Both glue files were patched with the diff between glue generated before
    and after the change (ZigGlue.roc of f25da45), not regenerated whole: the web glue is from
    an older ZigGlue and the desktop glue has a hand-added `roc_inspect` (another agent's).
- **Hints.** `Attr.quiet` and `Attr.keeps_items` (methods on the nominal `Attr`; mode bits
  OR-ed, so handler codes are 20 to 27, which both compilers already accept). `Html.on_at`,
  `on_shape` and their event forms stay, their docs point to the methods. (W6, 2026-11-24, removed
  `Html.on_at`, `on_input_at`, `on_click_at` and `.quiet()` for Html: `.writes("path")` or a
  `scope`, and `[].f` for an item field; `Attr.quiet` stays for `Dvui`.) `Dvui`'s `_at` and
  `_shape` variants are untouched (the `Dvui` rework removes them).
- **`Dvui.focus_try`** added (`Lift.focus_try`).
- **New desktop test app** `tests/desktop/apps/gates.roc` with `tests/desktop/scripts/gates.txt`
  (in `desktop-test-engine` and `desktop-test-dvui`): a write outside the gated part and list
  calls 1 hole, a part write 2, a row edit 5 (the nested gated list of the row: keys and the new
  cell only), a move with an edit of the moved row 6 (the moved row's nested list is not gated).
- **Web sizes** (`--opt=size`, the 24 web apps, the flags of `scripts/roc-build-app.sh`, against
  `.tmp/pin/sizes/f25.txt`): every app grows by 2.0 to 4.5 KB (mean 3.26 KB; counter +3.5 KB,
  todomvc +4.5 KB), although no web app uses a gate. Split for counter: about 1.0 KB of Roc (the
  `Gate` arms of `lift`, `lower_node` and `render_at`, the `gates` list; was 1.26 KB with the doc's
  op field) and about 2.5 KB of the check host (the gate rule in `reconcile` and `refreshSlot`,
  `callDiff` with its map list, the moved-item counter, the `BEFORE` snapshot in the write paths,
  the `gate` reason of `verify`; the release host object grows 3.7 KB). The host code is reached
  at run time (`HAS_GATE`), so the linker cannot drop it from apps without gates; dropping it
  would need a host flavor without gates chosen per app. Not done: the gate is the feature the
  web defaults switch to at the next breaking release.
- **Re-baselined goldens** (only the hole-call counts of step lines changed, every one down;
  the task traces, tree ops and mount lines are the same; checked by a diff that ignores the
  counts): `tests/desktop/sched/{rules,lists,scopes,crash,uploads,checks}.expected` (calls of the
  changed lines 358 → 153, 103 → 43, 36 → 18, 28 → 13, 35 → 6, 29 → 4). The cause is the gated
  `Dvui.each`: a root write that leaves a list alone no longer calls its keys hole and items, and
  an item's `With` handler that returns its item unchanged (a task starter) leaves the list equal,
  so it calls nothing in the list. Also `tests/desktop/scripts/todos.txt` (`click #theme`: 9 → 4)
  and `tests/unit/desktop/Todos.roc`'s `probe` (`[4, 7, 7, 7, 9, 5]` → `[4, 7, 7, 7, 4, 5]`).

### Batch 1: test runner and CI (improve-C)

From `docs/gpu/improve-C-effects-tooling.md` T1 (1.3, 1.6) and the CI items (4, 9.4).

- **Files.** New `platforms/desktop/host/runner.zig` (`--boink-test`: a child process per run,
  seeds, golden, JSON report, time limit), `checks.zig` (shared by `script.zig` and `loop.zig`:
  `text "..."` selectors, the exactly-one rule, nearest-match hints, `expect
  model|requests|counters`); `main.zig` (the `--boink-*` namespace, `VERSION`, `ROC_NIGHTLY`);
  `script.zig` (uses `checks.zig`; a new failed inline `expect` fails the step; flushes each
  step's lines); `tasks.zig` (request log, `Counters`, `seed_override`, `trace_flag`, `route` in
  real mode); `loop.zig` (`args` line, `checks.zig`); `roc.zig` (`expects_failed`);
  `platforms/desktop/main.roc` (`"roc_inspect": inspect_for_host`, `Str.inspect` of the model) and
  `roc_platform_abi.zig` (its extern, added by hand); `build.zig` (`desktop-test` step, the runner
  tests in `desktop-test-sched`); `examples/desktop/search.test.txt` and `.expected`;
  `tests/desktop/boinktest/`; `docs/desktop/TESTING.md`; `scripts/ci.sh`,
  `scripts/nightly-compat.sh`.
- **App author's command.** `zig build desktop-test [-Ddesktop] -Dapp=<app.roc> -Dscript=<file>
  [-- --boink-seeds 0..20 ...]`, or the installed binary `zig-out/desktop/<app> --boink-test <file>`.
  Without `-Ddesktop` the headless host (`main.zig` object), no DVUI fetch.
- **Runner.** The file's lines pick the host (`sim`, `real`, window steps, else engine). Each run
  is `fork`ed: a fresh host per seed (the task layer's globals are not reset between runs, so an
  in-process loop was not safe), a crash or a hang fails only that run, and the parent kills a
  run after `--boink-timeout` (120 s). Seeds: the first run's whole output is the reference; the
  others must have the same driver lines (trace lines may differ), as `tests/desktop/sched/run.sh`.
- **Old spellings kept.** `--script FILE` (in process, as before), `--run`, `--smoke`, `--input`,
  and `BOINK_SIM_SEED`, `BOINK_CHECK`, `BOINK_TRACE`, `BOINK_GOLDEN_WRITE`; the flags set the same
  variables (`setenv`) or the same host state. The existing `run.sh` drivers and every golden are
  unchanged: no existing script had an ambiguous interaction selector, so no migration was needed.
- **Deviation: `expect requests` is cumulative** (every request since the start, not since the
  last `expect requests`), so it is idempotent under `until`. **Counters** are by name:
  `started canceled ended writes dropped defers requests applied stale abandoned running`.
- **Deviation: the ambiguity rule applies to interaction steps only** (click, type, submit, toggle,
  slide, pick, fire, click_at, focus); `expect text SEL` keeps first-match (`@n` picks).
- **Deviation: `docs/desktop/TESTING.md`** (the task brief's name), not the design's
  `docs/DESKTOP-TESTING.md`.
  The search test lives next to the app (`examples/desktop/search.test.txt`, 1.6).
- **Not done (out of scope or off limits).** `Io.scripted`'s doc ("writes are dropped") is in
  `packages/core` (another session's area): TESTING.md says it instead. `stdin`/`env`/`file` world
  lines, `--boink-monkey`, T3 (`pf.Sim`), `--boink-trace=FILE.json` (Perfetto) are later items.
- **CI.** `scripts/ci.sh` runs pins, `roc fmt --check` (advisory: 42 files are not formatted
  today), `test`, `e2e-web`, `release`, every desktop step, `-Ddesktop` ones, `desktop-test`, and
  `desktop-test-window` when `DISPLAY` is set; one `zig build` at a time, each in a
  `systemd-run` scope (MemoryMax 16G, no swap, 1800 s). Pin check: every `roc:` in a `.roc`
  header, the host's `ROC_NIGHTLY` and `roc version` equal `.roc-version`.
  Two findings: (1) **`zig build -j1` mixed up app archives** in `desktop-test-real` and
  `desktop-test-window` (each binary ran another app: `stdio` behaved as `lines`, `todos` showed
  the dashboard); with Zig's default jobs the same steps pass. Root-caused and fixed in "Batch 1:
  integration" below (a shared `o/<digest>/app.a`). (2) `e2e-web` fails here with "failed to start filesystem watching" (the
  user's inotify instances are used up by other processes); ci.sh runs it through a
  build-then-exec `roc` shim.
- **`scripts/nightly-compat.sh NIGHTLY`** downloads the nightly into `.tmp/nightly-compat/`, copies
  the working tree with every pin moved, runs `ci.sh` there with the new compiler, runs repros 1,
  2, 3, 4, 5 and 8 with both compilers (6 is a stress case and is never run), and prints
  pinned-against-new tables with regressions. Checked with a520eed (repros only plus two steps):
  it reports repros 1, 3, 4, 5 as regressions and 2's wrong output, as `roc-compiler-bugs.md`.

### Batch 1: integration

The core batch (improve-A) and the test runner and CI batch (improve-C) were verified apart;
this pass made the combined tree green.

- **Glue.** Both batches edited `platforms/desktop/host/roc_platform_abi.zig` by hand (the core
  batch with a diff, the runner batch with `roc_inspect`). Regenerated whole from the combined
  `platforms/desktop/main.roc` with `roc glue <roc-up1115 = f25da45>/src/glue/src/ZigGlue.roc`
  (into `.tmp/integ/glue/`): it equals the patched file but for one comment, so the file is now
  the plain generator output (`Template` = `{ gates : List(Box(..)), ops }`, 48 bytes;
  `Template.Pair` = `__AnonStruct_e035cbf1eb8ca6c7`; `roc_drop_diff`, `roc_inspect`). The web
  glue (`platforms/web/host/roc_platform_abi.zig`) was also checked against a fresh
  generation: every `Template`, `Pair`, `roc_drop_diff` part is the same; the rest of the
  difference is the newer generator itself (`capture_size` in erased callables, `RocOpaqueList`,
  no `decref` on records that hold a model box), so it is kept as patched, not regenerated.
  Host uses of the new layout checked: `engine.zig` (comptime layout checks, `addTemplates`
  passes `t.gates`, `LOWERED` decref at teardown), `main.zig`'s `node`/`template` walker (reads
  `ops`, drops the whole template), `checks.zig` (`roc_inspect`). The teardown crash the runner
  batch saw ("incorrect alignment" in the Template decref) does not occur on the combined tree:
  it was the mid-way state of the core batch (host built against the old 24-byte `Template`);
  every desktop step ends with "live 0" at `--opt` speed and dev.
- **`zig build -j1` app mixup: root cause.** Every `roc build` Run step wrote
  `--output=<o/DIGEST>/app.a` with `has_side_effects = true`. For such a step Zig 0.17's Run
  (`lib/compiler/Maker/Step/Run.zig`) names the output directory `o/<man.hash.final()>`, and that
  hash covers the argv strings and output basenames only: `addFileArg` and `addFileInput` paths
  go to the manifest's file list (`Cache.Manifest.addInputPath`), not into `man.hash`. So all
  apps built with the same flags shared one `o/<digest>/app.a` (11 apps of `desktop-test-real`:
  one path, seen in the old logs). With several jobs each link usually ran right after its
  build; with `-j1` the chained builds ran first and every binary linked the last app built.
  **Fix** (`build.zig`): every app archive is named after its step, app and opt
  (`engine-counter-speed.a`, `real-stdio.a`, `sched-…`, `dvui-…`, `smoke-counter-…`,
  `test-<app>.a`, `window-<app>.a`/`run-<app>.a` through a new `tag` parameter of `link.app`),
  with a comment at `addDesktop`. The fiber test platform's `app.a` is not a side-effect step
  (its digest includes the inputs) and is unchanged. Proved: `-j1 desktop-test-engine`,
  `-j1 desktop-test-real` (11 distinct archive paths, all pass), `-j1 desktop-test-window
  -Ddesktop`, and the default-jobs CI run. The ci.sh note about `-j1` is removed (`CI_JOBS`
  stays as an option).
- **Formatting.** The core batch left `packages/core/Lift.roc`, `packages/core/Template.roc` and
  `platforms/web/main.roc` unformatted (all three were formatted at HEAD): `roc fmt`
  applied (parentheses around two `if` conditions, an expect's `and` indent, `provides` order).
  `test`, `desktop-check` and `desktop-test-engine` re-run after it: pass.
- **`gates.txt` under the exactly-one rule**: every interaction selector in it (`#other`,
  `#bump`, `#edit`, `#flip`) matches one node; it passes in `desktop-test-engine` and
  `desktop-test-dvui` at speed and dev.
- **Full `scripts/ci.sh` on the combined tree** (default jobs, DISPLAY set): pins pass, fmt warn
  (advisory, 46 files before the formatting fix), test pass 58 s, e2e-web pass 330 s (through
  the shim), release pass, desktop-check 32 s, desktop-smoke 45 s, desktop-test-fiber 2 s,
  desktop-test-net 13 s, desktop-test-engine 12 s, desktop-test-sched 76 s (with the `--boink-test`
  runner tests), desktop-test-real 54 s, desktop-hello 34 s, desktop-test-dvui 72 s,
  desktop-test 62 s, desktop-test-window 26 s: all steps pass. No design problem found.

### Batch 1: size and copy follow-up

Two costs of the core batch were not accepted: every web app grew 2.0 to 4.5 KB at `--opt=size`
although none uses a gate, and an effectful item handler copied the parts of its item it wrote
(`examples/copies_l3/app.roc`: 400 KB). Both are fixed; this supersedes the "F1 cost" and "Web sizes"
bullets of "Batch 1: core".

- **Web host flavors with and without the gate engine.** `host.zig` has a comptime option
  `gates` (`boink_options.gates`); `build.zig` builds four Boink hosts: check
  (`targets/wasm32/`), release (`targets/release/wasm32/`), check with gates
  (`targets/gates/wasm32/`) and release with gates (`targets/gates-release/wasm32/`). Without the
  engine `compile.zig` (`Compiler(..., use_gates)`) skips a gate op and compiles its child in its
  place, so a gated each or part is an ungated one (a gate only ever skips refreshes, so the page
  is the same), and every piece of the gate rule (`HAS_GATE`, `BEFORE`, `callDiff`, the masks,
  the moved counter, `SLOT_GATE`, `Why.gate`) is comptime-dead. Host objects: check 94,595 B,
  with gates 99,178 B; release 73,072 B, with gates 76,616 B.
- **An app opts in by its platform.** `platforms/web/main.roc` is the default (no
  engine). `build.zig` (`platformFlavor`, which replaces `releasePlatform`) makes `release.roc`,
  `gates.roc` and `gates-release.roc` from it (all gitignored, as `release.roc` was). The gates
  flavors also provide `roc_drop_diff` (the glue hook of `Template.Pair`): it moved out of
  `main.roc`, which keeps a marker comment that `platformFlavor` and `scripts/release.sh` replace
  (`host/roc_platform_abi.zig` is the glue of the gates flavor; unchanged). `scripts/roc-build-app.sh`
  `release` replaces `gates.roc` by `gates-release.roc` for an app on the gates flavor.
  `scripts/release.sh` bundles two more platforms, `boink-signals-gates` and
  `boink-signals-gates-check` (urls.txt, README.md's release table). Rejected: choosing the host by detecting gates
  (no Roc construct can make the linker keep or drop host code: the gate code is reached from
  `reconcile`, and a provided constant or lowering flag is a run-time value; detection by
  grepping the app is fragile for apps that get gates through a package). Html's `each_eq` and
  `focus_eq` say they need the gates flavor; `Dvui` is unaffected (the desktop engine always has
  the engine).
- **New example `examples/gates.roc` and `tests/e2e/gates_test.roc`**, the web twin of
  `tests/desktop/apps/gates.roc`: on the gates flavor the hole calls are those of the desktop
  engine (a write outside the gated part and list 1, a part write 2, a row edit 5, a move with an
  edit of the moved row 6), law "ok 5". The first browser test of the web gate engine. Checked
  by hand: the same app on `main.roc` calls 12 holes for the first write (ungated) and passes the
  same DOM checks and the law.
- **Lowering with shared appends** (`Template.lower_node`). Each node kind had its own
  `$acc.append(...)` and `$todo.append(...)`; LLVM copied the append code into every arm. Now one
  `match` gives the node's op, one `append` adds it, and a second `match` adds an element's
  attributes and the children. A subscription without a handler gives op code 0 (nothing; both
  compilers skip unknown codes) instead of no op. Measured on counter: -2,471 B. This pays for the
  Roc side of gates: a `View` variant costs about 450 B even with empty arms (measured: `Gate`
  with arms that only recurse, against no `Gate`), the lowering arm 450 to 700 B, the `lift` arm
  (a closure per part type) about 580 B in TodoMVC, the `gates` field 60 to 75 B; folding `Gate`
  into an existing variant needs a function of two models, which no existing hole type has.
- **F1: two protocols, chosen by the `each`** (superseded by RL2, docs/BOINK_CONSOLIDATE.md: every `each` reads and
  writes its item in place, and take and put are gone). `Lift.each` (and `each_eq`, `each_sel`,
  `each_with`, so `Html.each`, `Dvui.each`) takes the item out again while a `Ctx` item handler
  runs (`item_take`, `item_put`: swap to the end, drop; append, swap back): the item is unique and
  its write is in place, as before batch 1. New `Lift.each_computed`, `Lift.each_eq_computed` and
  `Html.each_computed` are for a list that the lens computes (a filter): the item stays in place
  (`item_read`, `item_write`, batch 1's protocol), any lawful lens round-trips, and a `Ctx`
  handler copies the parts of the item it writes. `item_put` checks that the list grew back by
  one and crashes with "the list lens computes its list (a filter), use each_computed"
  otherwise (a by-key filtered setter under `each` drops the item; checked: `lists.roc` with
  `Dvui.each` crashes there). The positional-setter case of F1 (hidden items reordered) cannot be
  detected through the lens and is documented (`Lens.roc`, signals 4.7).
  Rejected, measured at `--opt=size`: a `stored : Bool` field in `Lens` set by `Lens.new` and a
  new `Lens.computed` (the field alone +0.5 KB in await and review, +3.4 KB in stress: every
  closure that captures a lens grows; with the protocol chosen by a run-time branch in one
  closure, +1.4 KB more in await); a boxed `Lens` (+5 to +27 KB); a single protocol that is both
  in place and F1-safe (none exists: the item must leave the list to be unique, and a computed
  list's setter cannot undo a length change; a placeholder in its slot breaks by-key setters).
  The check in `item_put` costs 230 to 280 B in apps with `Ctx` item handlers.
- **Tests.** `tests/e2e/copies_test.roc`: `ItemCtx` and `SelItemCtx` are in place again
  (`in_place!`, as before batch 1); `examples/copies_l3/app.roc` has a third list (`menu`, an
  `Html.each_computed`) where a `Ctx` item handler copies exactly its 400 KB list
  (`one_copy!`, `ComputedItemCtx`) and a plain item handler is in place (`ComputedItem`); law
  "ok 13". Mutation: expecting `in_place!` for `ComputedItemCtx` fails with 400,092 B.
  `tests/desktop/apps/lists.roc` uses `Lift.each_eq_computed` (what `Dvui.each` is, over a
  computed list) with its by-key setter; the F1 section of `tests/desktop/scripts/lists.txt`
  passes unchanged (`a b d e`). Core expects: the F1 expect uses `item_write`, a new one pins
  `item_put` of a taken item. `compile.zig`: a test that a gate is transparent without the engine.
- **For `packages/dvui`** (not touched here): `Dvui.each`/`focus` keep their API and are copy-free
  again for `Ctx` item handlers. A filtered Dvui list needs a `Dvui.each_computed` wrapper
  (= `Lift.each_eq_computed`); until then `lists.roc` calls `Lift.each_eq_computed` directly.
- **Web sizes** (`--opt=size`, the 24 apps, flags of `scripts/roc-build-app.sh`; before batch 1
  `.tmp/pin/sizes/f25.txt`, batch 1 `.tmp/batch1/sizes/b2.txt`, now `.tmp/fu/sizes/final.txt`):
  every app is smaller than before batch 1 (-74 B todomvc to -1,587 B ports; copies with its
  batch-1 source -453 B, with its new third list +4,935 B). The gates example: 95,071 B on the
  gates flavor, 92,794 B on `main.roc` (the engine costs an app that uses it 2.3 KB).

| app | before batch 1 | batch 1 | now | batch 1 vs before | now vs before |
|---|---|---|---|---|---|
| await | 102488 | 105012 | 101892 | +2524 | -596 |
| blocks | 108367 | 111058 | 107860 | +2691 | -507 |
| calculator | 94963 | 98335 | 94023 | +3372 | -940 |
| copies | 102882 | 104900 | 107817 | +2018 | +4935 |
| counter | 80244 | 83749 | 79001 | +3505 | -1243 |
| debounce | 83480 | 86995 | 82050 | +3515 | -1430 |
| fetch | 102606 | 106111 | 101259 | +3505 | -1347 |
| hydrate | 100100 | 103434 | 99144 | +3334 | -956 |
| jsbench | 97649 | 100843 | 96740 | +3194 | -909 |
| keyboard | 90630 | 94153 | 89059 | +3523 | -1571 |
| modal | 82261 | 85794 | 80905 | +3533 | -1356 |
| navigation | 107638 | 111217 | 107384 | +3579 | -254 |
| ports | 83408 | 86935 | 81821 | +3527 | -1587 |
| promises | 101387 | 104746 | 100443 | +3359 | -944 |
| review | 167704 | 170676 | 167012 | +2972 | -692 |
| shared | 96801 | 100150 | 95912 | +3349 | -889 |
| stress | 145869 | 148777 | 145410 | +2908 | -459 |
| subs | 98003 | 100419 | 96963 | +2416 | -1040 |
| svg | 99060 | 102427 | 98113 | +3367 | -947 |
| tables | 93052 | 96422 | 92270 | +3370 | -782 |
| tasks | 143400 | 146940 | 142780 | +3540 | -620 |
| time | 90486 | 93827 | 89573 | +3341 | -913 |
| todomvc | 127561 | 132014 | 127487 | +4453 | -74 |
| upload | 102784 | 106212 | 101351 | +3428 | -1433 |

### Batch 1: Dvui rework (improve-B)

The "do now" items of `docs/gpu/improve-B-style-widgets.md` (1 typed props, 2 styles, 3 typed colors and
seed themes, 5 `lines`), improve-C 2 (`on_click_run`, `on_click_latest`, `on_submit_run`,
`on_input_latest`) and P2 (`Args`), and improve-A item 3 for `Dvui` (hints as methods). Section 4.9 has
the new vocabulary. The stub in `.tmp/improve-B/stub/dvui2/` was the starting point; its new widgets
(dialog, popover, menus, tabs, split, canvas, table, spans, radio, progress) are not in this batch.

- **Files.** `packages/dvui/{Dvui,Prop,Style,Color,Theme,main}.roc`; `platforms/desktop/Args.roc` (and
  `exposes [Args, Task, WebSocket]`, `import Args` in `main.roc`); `platforms/desktop/host/props.zig`
  (`disabled:` state props, `""` color) and `walk.zig` (the `disabled:` state); `build.zig` (`Args.roc` in
  the platform file inputs of every app build, the `styled` app in `desktop-test-dvui`); the 12 examples
  (10 changed); `tests/unit/desktop/{Todos,Form}.roc`; `tests/desktop/apps/layout.roc`, new `styled.roc`
  with `scripts/styled.txt` and `goldens/styled-{disabled,enabled,unmarked}.styles`; new
  `tests/desktop/typing/` (9 `bad_*.roc`, `ok_helpers.roc`, `check.sh`, run by `tests/desktop/check.sh`).
- **Capabilities follow the host, not the stub.** The host sends `click` only from buttons and containers
  and `hover` only from containers, so `Label` and `Image` have no `click` (the stub gave them one) and
  `on_hover` needs a new `hover` capability (the stub left it free). `shadow` and `opacity` are `box`, not
  `paint`, so the `State` marker (paint only) takes exactly what the host's state props take: `bg`, `fg`,
  `border`. `hover`/`pressed`/`focused`/`disabled` require `paint` of the widget they are on. `Window` has
  no `box` (no example sets one; its size is `size`). Markers: 11 (table in 4.9).
- **Where aliases**: `w.Dvui.Clickable` and `w.Dvui.Styleable` (checked in `ok_helpers.roc`).
- **`Prop` is its own module** (as the stub: a method named like a `Dvui` function shadows it inside
  `Dvui`). `Prop.static` stays public: the layout test's bad page writes `hover:radius` and
  `pressed:width` with it, since the typed functions now reject them at compile time.
- **Hints.** `on_input_at`, `on_submit_shape`, `on_click_shape` are removed; `Prop.quiet` and
  `Prop.keeps_items` set the mode bit on every handler of the prop (`Attr.quiet`/`keeps_items`).
  `todos.roc` and the Todos probe use them; their hole counts are the same (`todos.txt` `expect calls`,
  the `probe` expect).
- **Style.** The stub's record without `text_align` (the host has no such prop; it is a later item) and
  with `min_height`/`max_height`. `Align` and `Weight` gained `Auto`/`Inherit` (write nothing);
  `Dvui.Align`, `Size`, `Justify`, `Weight` are aliases of the `Style` types, so app annotations keep
  working. **Deviation: `sampled` writes no reset lines.** The stub wrote `hover:bg ""` for a state that
  goes back to the default, but the host's `.none` in a state means "not set", so the base would show
  anyway; the doc of `sampled` says to give the state its own value. Fields other than `bg`, `fg`,
  `border` that differ in a state are still written; the check host reports them as unknown props.
- **Host, ~40 lines.** `StateProps` `disabled` (props.zig), applied in `options` while the node is disabled
  and has `disabled:` props, last over hover/focus/press (`stateOf` got a fourth state). A node with its own
  disabled look is not grayed (no half alpha, no `grayed` button) and its hover, press and focus colors
  are off while disabled (`ownDisabled`). `props.color("")` is `.none`: a `bg_of` hole that returns
  `Default` clears the fill (`styled-unmarked.styles`). Tests: the props.zig unit test and the parser
  table test, and `styled.txt` (the disabled look: `bg=#dddddd fg=#808080`, not grayed; the plain disabled
  button grayed `7f`; the reset).
- **Colors and themes.** As the stub: 21 roles plus `Custom(Str)` (wire `@x_<name>`, so an app token
  cannot shadow a role), `from_numeral` hex literals, `mix`/`alpha`; `Theme` is six seeds with `extra` and
  `overrides`, `light`/`dark`; roles derived with fixed mixes and a luma choice of the text on each fill.
  **Not done:** Terrocotta's contrast-ratio search and `Theme.validate`, `theme_auto` (phase 14 item),
  state-shade roles, and the host token table for the new roles (`primary_text` → `highlight.text`, ...):
  tokens resolve from the window's table, only the built-in DVUI widgets do not see the new roles.
  `signup.roc`'s `Token("primary_dark")` (no theme defined it, so the pressed color never showed) is now a
  `styled` function over `Primary`, `PrimaryWeak`, `PrimaryStrong`, `Control`, `PrimaryText`, `TextMuted`,
  with `Dvui.theme(Theme.light)` on its window (without a theme those roles would resolve to nothing).
- **Tasks-first handlers.** `on_click_run`, `on_click_latest`, `on_submit_run`, `on_input_latest` as in
  improve-C 2.3, typed (`click`, `submit`, `edit`). `signup.roc` (and the Form probe) post from an `Io`
  task (`on_click_run(|m| { ..m, status: "sending" }, submit!)`) instead of `ctx.post!`; `search.roc`'s
  imperative input uses `on_input_latest`; the `|m, _ctx|` handlers of `uploads.roc` and `ticker.roc` are
  plain `on_click`/`on_submit` (their sched goldens did not change). `checks.roc`'s submit keeps
  `on_click_with` (it starts the task only in some states).
- **`Args` in the platform** (`pf.Args`: `list`, `first_or`, `get`, `flag`; 6 expects), as improve-B 5
  recommends. **Deviation from improve-C 8**, which puts it in core: core is another session's area in
  this batch, and the argument contract is the platform's. It can move to core unchanged if the web
  platform wants it. The 8 copies of `arg_or` in the examples are gone; `Args.first_or`
  skips empty arguments (the old helper gave the default when the first line was empty).
- **`Dvui.lines`** replaces the copies in `chat`, `dashboard`, `search`, `ticker` and `stdio`.
- **Wire output.** The existing render expects of `Dvui.roc` are unchanged but for the token spelling;
  new expects pin that a chain, `Prop.all`, a hex color and a `Style` give the same attributes as the
  list form, the `styled` sampling, the `disabled:` prefix, `lines` and the hint bits.
- **Compiler.** All 12 examples check and build at `--opt=speed -j1` (`tests/desktop/check.sh`); the
  phantom types and `where` clauses gave no crash and no slower check. One finding: `expect Style.new == {}`
  (a nominal record with `??` defaults compared with an empty record literal) crashes `roc test` in
  monotype ("guarded list invalidated: monotype.Type.Store.spans"); `roc check` passes it. Avoided (the
  expect compares two built styles instead); not yet reduced to a repro file.
- **Re-baselined goldens** (rects all unchanged): `tests/desktop/goldens/layout-{column,text,style,
  style-dark}.styles`: the theme line and the separator's color, because `layout.roc`'s themes are now seed
  themes, which derive `border`, `control`, `control_text` and `danger` where the old token lists left
  DVUI's defaults; `tests/desktop/scripts/layout.txt` `expect restyled 4` → 5 (the separator follows the
  derived `border`, which now differs between the two themes); `tests/desktop/scripts/todos.txt` and
  `tests/desktop/window/todos.txt`: the `theme` attribute is the 21 derived roles of `Theme.light`/`dark`
  (was four app tokens); `tests/desktop/sched/signup.expected`: one more `@80 t1 write` (the task's
  `io.write!`, then the identity end write every `Ctx`-started `Io` task has; the reply effect had one).
- **Full `scripts/ci.sh`** on the tree with this batch (and the concurrent core follow-up's uncommitted
  changes), default jobs, DISPLAY set: pins pass, fmt warn (advisory, 43 files; the new `packages/dvui`
  modules, `Args.roc`, `styled.roc` and the typing cases are formatted), test 62 s, e2e-web 359 s, release,
  desktop-check 41 s (with the typing cases), desktop-smoke 49 s, desktop-test-fiber, desktop-test-net 13 s,
  desktop-test-engine 14 s, desktop-test-sched 46 s, desktop-test-real 56 s, desktop-hello,
  desktop-test-dvui 21 s, desktop-test, desktop-test-window 26 s: all steps pass.

### Batch 2A: phase 15 and widgets

Phase 15 (culling, focus and hover events, typed shortcuts, the IME guard, slider and select automation,
`image`/`icon`) and the new widgets (dialog, popover, context menu, menus, tabs, split pane, expander, rich
text spans and links, radio group, progress bar). Part B (phase 16) ran at the same time in walk.zig,
props.zig, script.zig, Dvui.roc and build.zig; both sets of edits are additive.

- **Files.** New `platforms/desktop/host/widgets.zig` (the walk of every new kind, `image`/`icon`, rich
  labels, `select` through `DropdownWidget`, slider tracking, the IME helper, key subscriptions) and
  `platforms/desktop/host/cull.zig` (scroll areas and culling). `walk.zig`: the new kinds go to
  `widgets.walk`, `scroll` to `cull.scroll`, a `walkSeq` hook for culled sequences, `focus` and `hover`
  records, the composing guard in `walkEntry`, `Record.sub` (key subscriptions dispatched with `E.fire`),
  a few helpers made `pub`. `tree.zig`: 15 kinds, `struct_epoch`/`move_epoch`. `props.zig`: `open`,
  `placement`, `accel`, `fraction`. `script.zig`: the driver commands below. `Dvui.roc`: the markers
  `Overlay`, `MenuItem`, `Tabs`, `Split`, `Span`, `Progress` (and `accepts_hover` on `Button`), the types
  `Placement`, `Mod`, `Key`, the widgets of 4.9. `build.zig`: `overlays`, `controls`, `cull` in
  `desktop-test-dvui`. Tests: `tests/desktop/apps/{overlays,controls,cull}.roc`, their scripts, the
  goldens `overlays-{start,menu,dialog,popover,tabs,split}.rects`, `controls.{rects,styles}`, five typing
  cases (`bad_{dismiss_on_button,ratio_on_tabs,click_on_span,accel_on_button,shortcut_key}.roc`). Example:
  `examples/desktop/widgets.roc` (asset `examples/desktop/assets/dot.png`).
- **Culling.** A scroll whose content (or its only column/row) holds at least 64 children is culled: the
  host keeps each child's measured main-axis size (by handle, checked against its generation), prefix
  sums, and an estimate (the mean measured size) for the unmeasured ones; the visible range is a binary
  search plus one item of overscan on each side, a leading and a trailing spacer stand for the rest.
  The first frame walks 50 items to measure. Culled items are never unmounted (the tree keeps them; only
  the walk skips them), and their dirty flags are cleared so the next walk does not see stale work. When
  a structural change (insert, remove) lands above the viewport, the first visible item keeps its place
  on screen (`Tree.struct_epoch`); a keyed move (`move_epoch`) keeps the offset instead. 100k rows: about
  60 us average walk + dispatch, under 190 us worst (ReleaseSafe, testing backend); 17 rows walked.
- **Focus and Tab.** `on_focus` gets `True`/`False` on focus changes of any focusable widget, `on_hover`
  on a button's hover changes; Tab order is DVUI's (`tab_index`, `no_tab`). A culled item is not walked, so
  Tab never reaches it: Tab inside a long list stops at the last walked row (the list does not scroll to
  the next one).
- **Keys.** `shortcut([Ctrl, Shift], Z, f)` is typed (`Dvui.Mod`, `Dvui.Key`); the wire string is
  unchanged (`shortcut\nctrl+shift+z`). Modifiers match exactly. A press with Ctrl/Alt/Cmd or a function
  key goes to the matching shortcuts *before* the walk unless it is one of DVUI's keybinds (copy, select
  all, word moves, ...): a focused text entry marks every key handled, so `ctrl+s` would otherwise never
  reach a shortcut. Other keys go after the walk to shortcuts, then to `on_key_down`, if no widget took
  them. Tab and modifier keys never. Subscriptions run in node order, main window only.
- **IME.** While a text entry has preedit text (DVUI's `.selected` text event), no `input` record is sent
  and no model value is spliced into its buffer; the commit is one `input`.
- **Overlays.** `dialog`: a modal floating window centered on the window; Escape or a press outside sends
  `dismiss`. `popover` with `open_of`: model-owned, placed by `placement` at the anchor, Escape or a press
  outside sends `dismiss`; without `open_of`: a hover popover (DVUI's interactive tooltip), `on_open`
  gets the host state. `context_menu`: DVUI's context widget and floating menu. `menu_item` clicks close
  the whole menu chain. `tabs` builds a `switch` over the selected key; `split`'s ratio is host state
  unless `ratio_of` is given (`on_split` gets 4 decimals). `expander`: host-owned unless `open_of`.
- **Driver (DVUI testing backend).** `slide` drags the knob (from its center to the value's point);
  `pick` opens a select and clicks the option, or clicks a tab or radio; `press`, `context`, `hover`,
  `drag`, `compose`, `scroll`, `wheel`, `mark_top`, `bench`; `expect shown|culled|walked_max|offset|
  top_kept|offset_kept|walk_us` (script.zig header).
- **Deviations.** Culling covers any long sequence in a scroll, not only `each`. Images load synchronously
  on the UI thread into a host cache (not on the I/O thread). The string `shortcut` is gone. Anchor
  compensation applies one frame after the change. No spinner (it would refresh forever). Hover popovers
  open only when the pointer's subwindow is the popover's (a menu over the anchor does not open it).
  `examples/desktop/signup.roc`'s age slider is now 200 px with `step(1)`, so a real knob drag lands on 42.
- **Open.** The window driver (`loop.zig`) has no `pick`/`slide`/`hover`/`drag` yet (tabs cannot be
  switched in `desktop-test-window`); a manual IME check (ibus) was not done; Tab does not scroll a culled
  list; key subscriptions of child windows; culled items' size estimate is the mean, so the offset of a
  far jump drifts while rows get measured (`expect offset` holds only near measured rows).

### Batch 2B: phase 16, themes, fonts

Phase 16 (child OS windows, per-window themes, fonts, HiDPI) and improve-B items 6 and 7 (system light/dark,
state-shade roles, the host token table, text alignment, a monospace family, the pointer cursor,
`Theme.validate`). Part A of the batch (phase 15 and the new widgets) ran at the same time in the same files;
these edits are additive.

- **Files.** New `platforms/desktop/host/windows.zig` (child windows, per-window themes, the color scheme,
  `font_face` files and variants, `@sans`/`@mono`/`@serif`, the cursor, `BOINK_SCALE`); `walk.zig` (the
  window case hoists child windows and loads faces through `windows.zig`, `walkNode` public, the scheme in
  `applyTheme`, the new roles in `wellKnown`/`buildTheme`, `text_align`, the cursor; the old `loadFont` and
  its file reader moved to `windows.zig`); `props.zig` (`theme_dark`, `text_align`, `cursor`, the
  `font_face` variant field, `fontVariant`); `loop.zig` (the scheme each frame, main-window `on_close`,
  exit when no window is mounted, `SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE=0`, `content_scale`, the OS window
  limit raised to 32; input lines `close SEL`, `quit`, `scheme`, `expect windows`, `screenshot PATH SEL`,
  events into the node's own DVUI window); `script.zig` (`scheme light|dark`, `BOINK_SCALE`,
  `BOINK_COLOR_SCHEME`, logical rect goldens, a `text_align` style fact); `packages/dvui/{Color,Theme,Dvui}.roc`;
  `build.zig` (`windows` in `desktop-test-dvui` and `desktop-test-window`, two `BOINK_SCALE=2` runs,
  `-Dfreetype`); tests: `tests/desktop/apps/windows.roc`, `scripts/windows.txt`,
  `goldens/windows-{main.rects,light.styles,dark.styles}`, `window/windows{,-hidpi}.{txt,dispatch}`,
  `window/run.sh` (two runs in DVUI's `src/fonts`).
- **Child OS windows (6.13).** The main window is the first `window` child of the root. Any other mounted
  `window` node, wherever it is (`windows.roc` nests the child in the main tree under `Dvui.show`), is
  skipped by the walk of its parent (`windows.hoist`) and walked after the main tree inside
  `dvui.osWindow(.., .{ .id_extra = gen << 32 | handle, .open_flag = &child.open, .theme })`, in the main
  window's frame; DVUI closes the OS window in the first frame that does not walk it, so it is open exactly
  while mounted. The open flag lives in a gpa-allocated `windows.Child` (DVUI keeps the pointer for the
  OS window's life), freed two frames after the window stops being walked. The title goes to the OS
  window only when it changed; `size`/`min_size` are initial. A user close: with `on_close` a `close`
  record (synthetic, same frame), without it the window stays and a check line says so. DVUI's limit of 5
  child windows is raised to 32 (still a fork-bomb guard). On DVUI's testing backend (no child windows)
  the window is walked in place, as before; the headless test closes it with `fire #prefs close ""`.
- **Main window close.** `SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE=0`, so a close request is not a quit. With
  `on_close`, a close request re-opens DVUI's flag and queues `close` for the next frame: the model
  decides. The app ends when no `window` node is mounted (`Quit` in `windows.roc` unmounts it) or on
  an SDL quit (SIGTERM, SIGINT: seen in the frame's events, the window closes even with `on_close`).
  Without `on_close` a close request ends the app as before. The input driver ends a run with a quit
  when the main window has `on_close` (else the model could keep it open).
- **Per-window theme.** Each child OS window builds its own `dvui.Theme` from its tokens (`buildTheme` on
  the scheme's base) when it opens, when its `theme` value changes and when the scheme changes
  (`dvui.themeSet` inside its frame; counted in `expect themes`). Tokens inside it resolve against its
  table and its DVUI theme.
- **System light/dark (`theme_auto`).** `Dvui.theme_auto(light, dark)` writes `theme` and `theme_dark`.
  The host sets `Walker.dark` before every walk: the input driver's `scheme`, else `BOINK_COLOR_SCHEME`,
  else `SDL_GetSystemTheme()` (SDL caches it; a change is an SDL event, so it wakes the loop and the next
  frame restyles: live switching with no Roc call). With a known scheme the base theme is DVUI's Adwaita
  light or dark (what DVUI picks at start); unknown keeps the theme DVUI started with. On this machine
  SDL reports no preference ("scheme unknown" under X11 and Wayland: the portal's color-scheme is 0), so
  the tests set the scheme. Not done: `Dvui.on_scheme` (a subscription for app logic).
- **Roles.** 8 state shades in `Color.Role` and `Theme.roles` (29 roles): `SurfaceHover/Press`,
  `ControlHover/Press`, `PrimaryHover/Press`, `DangerHover/Press`, mixed toward the text seed (darker on a
  light theme, lighter on a dark one: 20/40, 30/60 of `Control`, 40/80 of the fill). The host's DVUI theme
  takes them (`fill_hover`, `control.fill_hover`, `highlight.fill_press`, ...) and `primary_text` →
  `highlight.text`, `danger_text` → `err.text`, so built-in widgets match; `wellKnown` maps all of them for
  unthemed tokens. `Color.contrast` (WCAG 2 ratio) and `Theme.validate : Theme -> List(Str)` (text and
  control text and primary text 4.5; muted, status texts and the focus color 3); `readable` now picks the
  seed by contrast ratio instead of luma distance, which fixed `Theme.light`'s `warning_text` (white on
  `0xb77e33` was 3.5:1, now near-black at 5.3:1). `expect Theme.validate(Theme.light) == []` and dark hold.
- **Fonts.** Every `font_face` attribute of a window loads one file into that window's DVUI font database
  (fonts are per `dvui.Window`, so a child window loads its own), skipped when the window already has that
  family, weight and style. `Dvui.font_face_variant(family, Bold|Italic|BoldItalic|Regular, path)` writes
  `family\tpath\tbold`; the source gets that weight and style (DVUI's `addFont` takes a family only), so a
  family has real faces: Hack Bold is 8 px per glyph as the regular (monospace), where DVUI's synthetic
  bold is wider. A relative path is tried from the working directory, then next to the executable (the
  doc's "relative to the app"). A failed file is reported once. `Dvui.font_family(Sans|Serif|Mono|Family)`
  writes `@sans`/`@serif`/`@mono`: the theme's body font, Vera Serif, the theme's `font_mono` (Vera Sans
  Mono with real bold and italic).
- **FreeType or stb_truetype: stb stays.** Measured with `-Dfreetype` (new option, window host only):
  the `windows` app links 43.6 MB with FreeType against 40.2 MB with stb (ReleaseSafe, +3.4 MB); the whole
  window suite passes with either. FreeType hints: crisper stems at 10 px but wider, uneven spacing
  ("Preferences" grows the button by 6 px, serif text looks smaller), so every text rect would differ from
  the goldens. stb_truetype keeps one font engine for goldens and windows; FreeType is a build flag away.
- **HiDPI.** Props are logical pixels; DVUI scales by the window's pixel density (SDL's
  `HIGH_PIXEL_DENSITY` window and the display's content scale). `BOINK_SCALE=2` multiplies DVUI's
  `content_scale` of every window (a HiDPI run on a 1x display) and, on the testing backend, makes the
  window 2x physical pixels. Rect goldens are now written in logical pixels (the physical rect divided by
  the natural scale): unchanged at scale 1; at scale 2 they are compared within 2 px or 8 %, because DVUI
  snaps each glyph advance to a physical pixel (`layout` within 2.5 px; `windows` within 11.5 px: the
  25-glyph mono line is 212.5 instead of 201, 5.7 %). Scripted clicks use the scaled tag rects and work.
- **Text alignment, cursor.** `Dvui.text_align(Left|Center|Right)` → `LabelWidget.align_x` (labels; a
  `Words` or selectable text layout has no alignment). `Dvui.cursor(..)` on any node (the innermost
  hovered node that sets one wins); an enabled button shows the pointer by itself (clickable containers
  already did).
- **Tests.** `desktop-test-dvui -Ddesktop`: `windows` (5 events: rect and style goldens for alignment,
  families, real faces, role tokens; `scheme dark` restyles 6 nodes with 0 Roc calls, `expect themes` 1 →
  2 → 3; the child mounted in place, typing into it, `fire #prefs close`, main `close` kept by the model,
  Quit unmounts all), the same at `BOINK_SCALE=2`, `layout` at `BOINK_SCALE=2` against the unchanged layout
  goldens. `desktop-test-window -Ddesktop`: `windows` (x11, 7 events: a child OS window opens (`expect
  windows 2`), the title follows, typing in the child, a child screenshot, the WM close of the child runs
  its `on_close` and the OS window goes (`windows 1`), reopen and Done, the main window's close kept by its
  `on_close`, idle 1 s 0 frames, Quit ends with code 0; exit check live 0, tasks 0, tree nodes 0) and
  `windows-hidpi` (BOINK_SCALE=2: open and close the child through scaled rects). Screenshots in
  `.tmp/screens/windows-{light,dark,child,hidpi}.png`.
- **Re-baselined.** `tests/desktop/scripts/todos.txt` and `tests/desktop/window/todos.txt`: the `theme`
  attribute strings (8 new roles appended; `warning_text` of `Theme.light` from `#ffffffff` to
  `#141414ff`, the contrast choice). No layout or styled golden changed (the theme line has no hover
  colors; rects at scale 1 are byte-identical).
- **Open.** `on_scheme`; a check-host test of a child window without `on_close` (the check line exists,
  but the window driver fails on any check line); per-glyph snapping makes HiDPI text widths differ by a
  few percent (DVUI's `snap_to_pixels`); `flow` justify End/Between/Evenly and `grid` x-alignment are
  unchanged (still DVUI's `start|center`, no check line); the cairo libdecor plugin.

### Batch 3B: styles from the model, tables, canvas, drops, a11y

The remaining "later"/"next" items of `docs/gpu/improve-B-style-widgets.md` (B2 later, B4 table/canvas/
fit, B6 grid columns and percent, B7 presets/toggle-free items, ranked items 9 to 14) and the open items
of batches 1B, 2A and 2B in this area. Parts A and C ran at the same time; the shared files (`Dvui.roc`,
`build.zig`, `script.zig`, `checks.zig`) got additive edits only.

- **Files.** `packages/dvui/{Dvui,Style,Theme,Prop,main}.roc`, new `packages/dvui/Icon.roc` (333 tags,
  generated by new `scripts/gen-dvui-icons.py` from DVUI's `src/icons/entypo.zig`);
  `platforms/desktop/host/widgets.zig` (grid columns, table, canvas, plot, reorder, toasts, drops, image
  fit, `on_scheme`, child-window key subscriptions), `walk.zig` (state radius/shadow/opacity, `Pct`,
  `line_height`, accessible names, suggestions, the flow justify check line, pending window
  subscriptions), `props.zig`, `tree.zig` (9 kinds, the packed `style` hole, `accessibleName`),
  `cull.zig` (Tab), `windows.zig` (child key subscriptions), `loop.zig` (file drops, driver commands),
  `script.zig` (`drop`), `checks.zig` (`name "..."` selectors); `build.zig` (`extras` in
  `desktop-test-dvui`, `widgets` in `desktop-test-window`); tests: `tests/desktop/apps/extras.roc`,
  `scripts/extras.txt`, `goldens/extras-{styles,grid,table,forms}.rects`,
  `goldens/extras-{styles,styles2,hover}.styles`, `tests/desktop/window/widgets.{txt,dispatch}`,
  `tests/desktop/apps/windows.roc` and `window/windows.{txt,dispatch}`, six typing cases
  (`bad_{fit_on_label,sort_on_column,pointer_on_button,suggest_on_checkbox,icon_name,style_of_on_span}`);
  example: `examples/desktop/widgets.roc` (a "Data" tab; ids for the window test; `theme_auto`).
- **Model-dependent styles: one packed hole.** `style_of(m -> Style)`, `styled_of((m, Status) -> Style)`,
  `style_if(cond, yes, no)` write one `style` hole whose value is `name\tvalue` lines (`Style.pack`);
  `style_if` encodes both styles once at build time (the hole only picks a string). On a change the host
  rebuilds the node's style from the prototype's static props and its other holes, then applies the
  lines (`Tree.restyle`); a bad line is a check line. State props now take `radius`, `shadow`, `opacity`
  too (paint only); the typed `hover(..)` still takes only `State` props (bg, fg, border), so a radius
  in a state comes through `styled`/`styled_of` sampling.
- **Grid columns, x-alignment, table (decided: host code).** `grid_cols([Px(60), Fill, Fit, Pct(20)], ..)`:
  `Fit` columns are as wide as their widest cell of the last frame (measured, one settle frame),
  `Fill` shares the rest, `Pct` of the content width. A plain `grid` with `justify(Center|End)` uses
  the same walk and places each cell's child on x. `table(props, lens, key, columns)`: a header of
  sort buttons (`on_sort(col, Asc|Desc, m)`; a second click flips; the model sorts), then the rows
  as a keyed `each` in a `scroll`, so 64+ rows are culled by `cull.zig` (100 rows: at most 30 walked).
  Header titles count for `Fit` widths (with room for the sort arrow). Not DVUI's `GridWidget`: its
  column sizing is per-frame and fixed-width; ours keeps rows in the tree and culling unchanged.
- **Flow justify End/Between/Evenly (decided: check line).** DVUI's flex box places lines at start or
  center; `<flow> justify end: a flow takes start or center only` once per layout change.
- **Canvas, plot.** `canvas(props, m -> List(Shape))`: Rect, Frame, Line, Circle, Polyline, Polygon
  (convex), Label, retained (drawn from the hole's last value each frame, no Roc call), clipped;
  `on_pointer` gets Down/Move/Up/Wheel with button, logical coordinates; moves only while pressed, the
  last one per frame. `plot(props, m -> List(Series))` over DVUI's plot (no legend: labels are not drawn).
- **File drops.** DVUI's SDL backend ignores `SDL_EVENT_DROP_FILE`; `loop.zig` adds an SDL event watch
  that collects DROP_BEGIN..COMPLETE (paths and the point), and after the frame's events hands them
  to `widgets.dropFiles`: the innermost walked node with `on_files` under the point, else the window's
  `on_files_dropped` subscription (child OS windows by SDL window id). Tested with real SDL drop events
  pushed by the window driver (`drop SEL "paths"`) and headless; no manual drag from a file manager.
- **Accessible names.** `a11y("Save")` and `field(caption, input)` (the caption names the first
  focusable widget inside) set DVUI's `Options.label`, which DVUI's AccessKit layer reads. Test
  selectors `click name "Save"` (headless and window). **Not verified with a screen reader:** the
  builds keep `.accesskit = .off` (enabling it pulls DVUI's prebuilt AccessKit C library as a lazy
  dependency); `-Daccesskit` is a build-option change away.
- **Smaller items.** `Pct(n)` sizes (of the parent's content rect of this frame); `fit(Contain|Cover|
  Fill|None)` on images (Cover crops through the uv rect); `line_height`; typed `Icon` (`icon(Check,..)`,
  `icon_named` for run-time names); `Prop.italic()`/`.equal()` and the same `Style` fields; style
  presets `Style.primary|secondary|danger|quiet` (status functions) and `card|badge|heading`;
  `suggest_of`/`on_suggest` (a combo box on DVUI's suggestion menu: Down + Enter picks);
  `reorder(props, lens, key, item)` (DVUI's reorder widget with a handle per row; the move is applied
  to the list behind the lens); `toasts(lens, key, item)` (a floating column 12 px from the bottom
  right; the model removes them, e.g. `on_click_remove`); `on_scheme` (once at mount, then on change).
- **Theme.** Hover and press shades of primary and danger now move away from their text color (were
  always toward the text seed, which made light text on `DangerPress` of `Theme.dark` 1.9:1);
  `Theme.validate` checks the text of primary and danger fills on their hover and press shades (3:1).
- **Batch 2 open items.** Window driver `pick`, `slide`, `hover`, `drag` (four moves, one per frame),
  `drop`, and `checks "..."` (expected check lines); `close SEL` on a window without `on_close`. Tab
  through a culled list: when the focus lands on an item outside the viewport, the scroll moves to show
  it, so the next item is walked (80 rows: Tab reaches row 69, shift+Tab back). Key subscriptions of a
  child OS window get that window's keys only (`windows.roc`: Ctrl+S in the child runs the child's
  shortcut, not the main one's). A child window without `on_close`: the WM close leaves it open with
  the check line (window test). Screenshots: `.tmp/screens/widgets-panes.png` (Panes tab after a tab
  pick), `widgets-data.png` (table, drawn canvas, plot, field, reordered list, presets, badge).
- **Style facts of buttons.** The test dump now records a button's options as drawn (with its state's
  look), so a hover radius shows (`extras-hover.styles` `radius=12`); no other golden changed.
- **Re-baselined.** `tests/desktop/goldens/windows-dark.styles` (`press_role` = `DangerPress` of
  `Theme.dark`: the new shade), `tests/desktop/scripts/todos.txt` and `window/todos.txt` (the dark
  theme's `danger_hover`/`danger_press`), `tests/desktop/scripts/layout.txt` and `apps/layout.roc` (the
  bad-prop page used `hover:radius`, which is valid now; it uses `hover:pad`), `window/windows.dispatch`
  (the new key records).
- **Tests.** `roc test packages/dvui` and `tests/unit/desktop`; `tests/desktop/check.sh` (16 examples,
  20 typing cases); `desktop-test-dvui -Ddesktop` (extras: 173 events at speed and dev); `desktop-test-window
  -Ddesktop` (all passed; widgets: 24 events, idle 1 s with the Data tab shown: 0 frames, 0 ticks);
  `desktop-test-engine`.
- **Not done.** Animations (DVUI animations ask for frames while running; nothing in the examples
  needs them, and idle CPU must stay 0: left out); `image_of`, bytes images, tree, colour picker, range
  slider, toggle switch; AccessKit on in the builds; column resize and per-column alignment in tables.

### Batch 3A: the rest of improve-A, follow-ups 1 to 7

The remaining improve-A items not marked "no" (P2 to P4) and `docs/gpu/followups.md` 1 to 7. A first
agent was stopped mid-way; its uncommitted work was reviewed, kept where sound and finished (see the end).

- **Files.** `packages/core/{Lens,Lift,Remote,Template,TestHost,View}.roc`, `packages/html/Html.roc`, the
  scope section of `packages/dvui/Dvui.roc`, `platforms/desktop/host/engine/{engine,compile}.zig`,
  `platforms/web/host/host.zig` (gates flavor, messages), one line each in
  `platforms/desktop/main.roc` (`Template.lower_checked`), `platforms/desktop/host/{main,loop}.zig`
  (`E.print_reports`); new `examples/desktop/pages/{app,Counter}.roc` with `tests/desktop/scripts/pages.txt`
  (in `desktop-test-engine` and `desktop-test-dvui`); `tests/desktop/check.sh` (also `examples/desktop/*/app.roc`);
  `tests/desktop/apps/lists.roc` and the end of `tests/desktop/scripts/lists.txt`; `tests/unit/TestHostTests.roc`
  (7 expects); `tests/desktop/sched/ticker.expected`; docs/desktop CONCEPTS, COOKBOOK, FIRST_HOUR, TESTING,
  TROUBLESHOOTING ("use each_computed"); this file's 9.3.
- **Lenses** (`Lens.roc`, 9 new expects): `filtered(items, keep, key)` (keyed merge: hidden items keep their
  places, a gone key leaves its place, kept places take the kept items in their new order, a new item goes right
  after its predecessor in the new visible list), `find(p)` (`Lens(List(a), Try(a, [Missing]))`), `case(split,
  wrap)` (a prism for `focus_try`; a write that leaves the case crashes), `put`, `lawful(lens, sample, f)` (the three
  laws on one sample), `map_local`/`map_shared` for `Lens.Shared` parts. `lists.roc`'s 20-line setter is now
  `Lens.filtered(...)`.
- **Policies.** `Lift.focus_policy(lens, policy, view)`: `focus` through a lens whose `over` runs `policy` on the
  parent after the child's write (so after handlers, replies and task writes; in place). `Lift.each_policy(lens,
  key, policy, item)`: `policy(key, model)` after every write from an item, also `on_list`, its removal and a
  `Ctx` handler's write-back (the item stays in place, `item_read`/`item_write`, so filtered lenses work). A policy
  may change sibling items, so it is gated with a **wide** gate: the first diff call answers `[True, True]`
  (not `[True]`) when the list changed, and both hosts and `TestHost` then compute the mask after an item write
  too and refresh the kept items whose bit is set (`reconcile`: `wide`). Without the gate engine (the web's
  default flavor) every item handler is marked `on_list` (mode bit 1, `up_all`), so the whole list refreshes.
  Limit: a handler of a nested `each` inside the row refreshes only that row on the web default flavor. Wrappers:
  `Html.focus_policy`/`each_policy`, `Dvui.focus_policy`/`each_policy`. Example: `examples/desktop/pages/`
  (`cap` vetoes a change that makes the two counters' sum exceed 5).
- **`memo`** (`Lift.memo(project, view)`, `Html.memo`, `Dvui.memo`): `focus_eq` through a read-only lens. A
  handler or a subscription directly in the view crashes when the view is built (`writer_in`); a write through it
  from a `switch` branch crashes when it runs. Not in `View` (it needs `Lens`; `View` cannot import it).
- **`switch_on(f, cases, branch)`** (`View`, `Html`, `Dvui`): a `Switch` keyed by the index of `f(model)` in
  `cases` (`==`); a value missing from `cases` shows nothing. `Dvui.switch_on` with `Lens.case` and
  `focus_try` in `pages/app.roc`.
- **Shared state.** `Lift.each_with_eq`/`each_shared_eq`: a wide gate on the list and on the shared state
  (shared state changed: every item refreshes, also after an item write; else only the changed items) instead of
  the `Str.inspect` fingerprint. `Dvui.each_with`/`each_shared` are these now (with `where` clauses on `==`);
  `Html.each_with_eq`/`each_shared_eq` are opt-in (gates flavor); `Html.each_shared` is unchanged (W6 removed all
  three from Html: `scope("xs|shared", each_with(lens, key, Lens.shared({}), item))`). Effect:
  `tests/desktop/sched/ticker.expected` re-baselined, hole counts only, every one down (mount 11 → 10, typing
  11 → 3, the on/off click 7 → 3).
- **Follow-up 1:** `Dvui.each_computed` (= `Dvui.each`, both `Lift.each_eq_computed`). `Dvui.each` keeps every item
  write in place: with the gate the model before a write is held anyway, so the take-out protocol of `Lift.each`
  would save no copy; a filtered lens (also `Lens.filtered`) round-trips under plain `Dvui.each`. `Dvui.each_any`
  stays `Lift.each` (stored lists only; any list since RL2).
- **Follow-up 2:** `Remote` derives `is_eq` (`is_eq : _`, an expect).
- **Follow-up 3:** `Lift.focus_keyed` and `Dvui.focus_keyed` are gone (no app used the `Dvui` one; the gated
  `focus` replaces it). `Html.focus_keyed` stays, deprecated (Html is released), as `Keyed(key, Lift.focus(..))`
  (removed in W6: `scope("path", focus(lens, view))`).
- **Follow-up 4:** the engine's broken-promise lines say "(a .quiet() hint, or on_select)" and "(a .keeps_items()
  hint)"; the web host names both the methods and the old `Html` names (`tests/e2e/promises_test.roc`).
- **Follow-up 5:** TESTING.md 5 says `Io.scripted` runs from an effectful program, not an `expect`.
- **Follow-up 6, decided: no web-side change, desktop fixed by `Dvui.each`.** Task nodes in the rows of a
  take-out `each` (`Lift.each`, `Html.each`, `Dvui.each_any`) over a filtered lens start through take/put: a
  by-key setter crashes ("use each_computed"); `Lens.filtered` reorders hidden items when a visible item
  before a hidden one starts a task. Routing task starts through the in-place path in `lift`
  (`Sub(..) => lift_attr(a, { ..z, take!: shared_take(z.get), put: over_put(z.over) })`) works (checked on the
  desktop: the new end of `lists.txt` passes with it under `Lift.each_eq`, and fails without it with
  `a|d|b|e`), but costs every web app with a lift at `--opt=size`: TodoMVC +487 B, subs +425 B, stress
  +5,778 B (a closure per lift instance); a variant without the record update still +409 / +1,952 B. Over the
  budget, so not done. A startup check is not possible (the lens is opaque; Batch 1 size follow-up). The docs say
  to use `Dvui.each`/`Html.each_computed` for computed lists; the new `lists.txt` section is the regression test of
  `Dvui.each` (toggle b, filter "active" so a hidden b sits between a and d, start a's task, back to "all":
  `a b d e`).
- **Follow-up 7:** 9.3 lists the steps of `build.zig`.
- **Loud checks.** (1) *An item action outside its list* (`remove_if`, `on_list`, `on_select` outside an
  `each`/`each_sel`): `Template.lower_checked` (the desktop platform's `view_for_host`, also for `switch`
  branches) lowers it to op 15 (`a` the event, `b` the function); `compile.zig` calls `compile.misplaced`,
  and the engine reports `remove_if (event "click") is not in an each item ...` in every build
  (checked by hand: `--script` fails the mount with it, `--run` prints it). `Template.lower` (the web) emits
  nothing: the attribute lowerer is a parameter of `lower_node` (`LowerAttr`), so the web apps carry no code for
  it; measured, an op of its own in `lower` cost every web app 95 to 340 B, and the web check host's report 150 B
  more. (2) *Duplicate keys and wrong hints in release builds*: the desktop engine runs its checks in every build
  (`CHECK`), and a run that nobody takes the report from (`--run`, a window without `BOINK_CHECK`) prints each new
  line to stderr once, at most 20 (`print_reports`, `flushReport`). So the desktop checks every hinted write, not
  every 64th. The web release host keeps no check (its size is the point of the release flavor). Tests: a
  `compile.zig` unit test, the `Template` expect of `lower_checked`.
- **Components.** The convention (a type module `Name :: [].{ Model, init, actions, ui }`, actions as named
  functions tested by `expect`, the view not named `view`, the alias/nominal name crash) is in CONCEPTS
  ("Components"), COOKBOOK and FIRST_HOUR (named handlers with `expect`), with `examples/desktop/pages/`
  (`Counter.roc`: 2 expects; `app.roc`: 3 expects of `go_counters`, `cap`, `Lens.lawful`).
- **`True`/`False`** in every example and in the desktop docs.
- **Not done.** The typed outbox (`Lift.Ask`, P4 "only if request fields prove error-prone": nothing in the repo
  needs it; the request-field pattern with `focus_policy` is documented); the web parts of the loud checks and
  follow-up 6 (size, above).
- **Web sizes** (`--opt=size`, the 24 apps, flags of `scripts/roc-build-app.sh`, against
  `.tmp/fu/sizes/final.txt`; now `.tmp/b3a2/sizes/t2.txt`; the tree includes part C's `Io.roc` changes):
  every app is smaller (-104 to -400 B) but `gates` (+24 B). Passing the attribute lowerer to `lower_node`
  shrank the lowering. Host objects: check 94,595 → 94,625 B (the message texts), release 73,072 B
  unchanged, gates 99,178 → 99,448 B (the wide gate), gates-release 76,616 → 76,794 B.

| app | before (fu final) | now | diff |
|---|---|---|---|
| await | 101892 | 101730 | -162 |
| blocks | 107860 | 107460 | -400 |
| calculator | 94023 | 93865 | -158 |
| copies | 107817 | 107682 | -135 |
| counter | 79001 | 78791 | -210 |
| debounce | 82050 | 81834 | -216 |
| fetch | 101259 | 101043 | -216 |
| gates | 95071 | 95095 | +24 |
| hydrate | 99144 | 98893 | -251 |
| jsbench | 96740 | 96560 | -180 |
| keyboard | 89059 | 88843 | -216 |
| modal | 80905 | 80689 | -216 |
| navigation | 107384 | 107272 | -112 |
| ports | 81821 | 81605 | -216 |
| promises | 100443 | 100257 | -186 |
| review | 167012 | 166857 | -155 |
| shared | 95912 | 95754 | -158 |
| stress | 145410 | 145204 | -206 |
| subs | 96963 | 96730 | -233 |
| svg | 98113 | 97848 | -265 |
| tables | 92270 | 92082 | -188 |
| tasks | 142780 | 142616 | -164 |
| time | 89573 | 89469 | -104 |
| todomvc | 127487 | 127172 | -315 |
| upload | 101351 | 101135 | -216 |

- **Tests.** `roc test`: core 44, html 38, dvui 101, platform 56, tests/unit 90, tests/unit/desktop 111, examples/desktop/pages 128 (all pass); `zig build test` passes; `tests/desktop/check.sh` (`desktop-check`: 16 examples, 20 typing cases); `desktop-test-engine` (counter, todos, signup, lists 28 events, gates, pages, at speed and dev); `e2e-web` via the ci.sh shim (pass, 354 s); `desktop-test-real` (all passed); `compile.zig` unit tests (desktop 6, web 13). `desktop-test-sched` and `desktop-test-dvui -Ddesktop` stop at another part's in-progress work (sched `rules` and `lists`: part C's task names `[#rows job]`; dvui: part B's new `extras` goldens), so their apps were run one by one with the same host objects: sched search, signup, scopes, crash, mirrors, dashboard, uploads, checks, chat, ticker equal at seeds 0 to 20 (rules and lists differ only in C's task names); dvui counter, todos, signup, lists, gates, pages, textsync, styled, overlays, controls, cull pass.
- **From the stopped agent.** Kept: `Lens.filtered`/`find`/`case`/`put`/`lawful`/`map_local`/`map_shared`,
  `focus_policy`/`each_policy` with the wide gate in both hosts and `TestHost`, `memo`, `switch_on`,
  `each_with_eq`, the gated `Dvui.each_with`/`each_shared`, `Dvui.each = each_eq_computed` and `each_computed`,
  `Remote.is_eq`, the `focus_keyed` removal, the engine messages, `print_reports`, the `True`/`False` edits,
  `lists.roc` on `Lens.filtered`, the TestHost expects. Fixed: three expects duplicated in `Lens.roc`; the
  `filtered` doc. Redone: the misplaced-action check (the first version put a `check : Bool` in the lowering
  stubs and never wired `lower_checked` into the platform; the report printed an empty function name; the web
  compiler and host had a report for an op the web never gets). Added: `pages`, the `lists.txt` F1 case,
  `Html.each_with_eq`/`each_shared_eq` (removed from Html in W6), the docs, 9.3, the size work.

### Batch 3C: effects, tooling, release (improve-C P2/P3, phase 17)

The remaining improve-C items not marked "no" (`docs/gpu/improve-C-effects-tooling.md` 5, 6, 7, 9,
10, items 5 to 7 and 9 to 17 of its ranked list), phase 17's release path B, and follow-ups 8
and 9. A first agent wrote most of the resource layer and was stopped before verifying it; this
pass verified it, fixed what was wrong and did the rest.

- **Files.** Platform modules `platforms/desktop/{File,Process,Timer,Clipboard,Desktop}.roc`
  (exposed by `main.roc`); host `jobs.zig` (a worker pool for disk work and child processes),
  `watch.zig` (one inotify thread for every watch), `applog.zig` (log and crash files),
  `oshooks_sdl.zig` (the window host's clipboard and choosers); `tasks.zig` (kinds 18, 19,
  30 to 56 on both hosts, the simulation's virtual files, children, choosers; named paths;
  the JSON trace; the log hooks), `guard.zig` (the pure-loop stop, `on_fatal`), `sched.zig`
  (`task_calls`), `roc.zig` (the main-stack crash message reaches the crash file), `main.zig`
  (`--boink-trace=FILE.json`, `--boink-monkey`, `BOINK_LOG=0` in test modes), `runner.zig`,
  `script.zig` (`monkey`), `loop.zig` (two lines: install the SDL hooks), `http.zig`
  (`max_bytes`, `BOINK_CA_FILE`); `packages/core/Io.roc` (additive: `Io.restrict`, `Allow`,
  `Request.max_bytes`); `packages/dvui/Dvui.roc` (additive: `task_or`). Tests:
  `tests/desktop/apps/{fsprobe,pureloop}.roc`, `tests/desktop/real/fsprobe.expected`,
  `tests/desktop/sched/notes.{txt,expected}`, run.sh additions in `real/` and `boinktest/`.
  Examples: `examples/desktop/notes.roc`, `lookup.{roc,test.txt}`. Release: `build.zig`
  (`desktop-release`, `desktop-release-smoke`), `scripts/package-desktop.sh`,
  `scripts/api-check.sh`, `scripts/cookbook-files.py`, `SECURITY.md`. Docs: `docs/desktop/`
  README (resources, release), COOKBOOK (4 recipes), TESTING, TROUBLESHOOTING; 5.3 above.
- **Kept from the stopped agent (verified by `desktop-test-real` and new sim tests):** the five
  modules, kinds 18/19/30-56 in `tasks.zig` with simulation support, `jobs.zig` (fork with raw
  syscalls only in the child, `close_range` above fd 3, own process group, pidfd waits, SIGTERM
  then SIGKILL after 2 s, stdout+stderr bounded together, an exec error through a CLOEXEC pipe,
  a spawned child's pump that stops reading at 1 MiB), `watch.zig` (file watches through the
  directory, so an atomic save is one `Modified`; a polling fallback when no inotify instance
  is left, which is this machine's state), `Io.restrict`, `max_bytes`, the `BOINK_CA_FILE` fix,
  `task_or`, `fsprobe.roc`. **Fixed:** `file` lines worked only after `sim`, but task nodes
  start at `sim` (now before or after it); the predecessor declared `tasks.os_hooks` but no
  window implementation existed (written: `oshooks_sdl.zig`). **Redone:** nothing else.
- **Finding (fixed): the law never ran per turn in real check runs.** Both hosts called
  `tasks.setCheckLaw(check)` and then `enableReal`, which resets `real` (`real = .{}`) and so
  cleared `check_law`: `BOINK_CHECK=1 --run` and window `--input` runs checked the law only where
  the driver did. `setCheckLaw` now survives `enableReal` (`check_wanted`). Every suite passes
  with the law really on.
- **API as built (deviations from the doc's 5.3 sketch).** `File.watch!(io, path, on_change!)`
  runs a callback per change inside its own `Task.scope!` instead of `next_change!` (the watch
  is then owned by that scope, so a `task_of` keyed by the path ends the old watch with no
  handle). `File.Err` has `TooLarge(U64)`; `read_max!`, `delete!`, `make_dir!`, `pick_dir!` were
  added; `data_dir!` returns a `Try` (it creates the directory). `Clipboard.text!` is
  `Try(Str, [Empty])`. `Desktop.open!`/`notify!` return `Try({}, [OpenFailed(Str), Canceled])`
  (they wait for `xdg-open`/`notify-send`, which can be missing). `Process.Cmd` has
  `max_output ?: U64`; `Proc` has `close_stdin!` and `kill!`. A denied `Io.restrict` call is
  status 3 (`denied: <kind>`); `Http.send!` maps it to `HttpErr(Network(..))`, so the error
  types did not grow. Kind 19 (a probe) lets `WebSocket.connect!` honour a restriction.
- **Choosers.** In a window SDL3's file dialogs (`SDL_ShowFileDialogWithProperties`: the desktop
  portal over D-Bus, else zenity; DVUI's SDL build compiles SDL's unix dialog sources); the
  answer comes back as a completion, so a canceled task's late answer is dropped as stale. Not
  covered by an automated test (the portal dialog is interactive). Headless: `BOINK_CHOOSER`.
  **Clipboard** in a window: SDL's; proven by the release smoke (Copy then Paste in the notes
  app, in an X11 window, through the path-B binary).
- **Named task paths.** A task node's path starts with the `id` of the nearest element around it
  (`[#search load roc]`); `nearestId` walks the tree from the subscription's node. Handler-started
  tasks keep `on click` (the handler's node is not known to the task layer). Two sched goldens
  changed only in those names (`rules`, `lists`).
- **Log and crash files** (`applog.zig`): every line the host prints for the user (task
  failures, crashes, the watchdog, busy tasks, fatal errors) also goes to
  `$XDG_STATE_HOME/<app>/log` with the UTC time, rotated to `log.1` past 1 MiB at the start;
  `guard.fatal` writes `crash-<ms>.txt` (message, the last 50 trace events from a ring kept in
  real mode, the live tasks), fixed buffers and raw syscalls only. Real mode only; `BOINK_LOG=0`
  and the test modes turn it off; the fd is closed before the exit check counts fds.
- **`--boink-trace=FILE.json`**: Chrome trace events (Perfetto): `thread_name` per task (its
  path), B/E spans per task life and per waiting kind (`wait kind N`), every trace line as an
  instant on its task's track. The real test parses it (99 events, 4 task spans, 44 waits for
  `tool`).
- **Pure-loop stop** (`guard.zig`, check runs only): a `timer_create` with `SIGEV_THREAD_ID`
  sends SIGALRM to the UI thread every second (no other thread's system call is interrupted);
  when the same fiber ran 5 ticks with no hosted call (`task_calls`), no fiber switch and no host
  code, the handler rewrites the saved context like the guard-hit path and the task is
  abandoned with the new reason `pure_loop` (R14 line, then the app goes on). Its doc said
  "the check build": there is no separate check build of the desktop host, so it is armed by
  `--boink-check`/`BOINK_CHECK=1`. Test: `pureloop.roc` (6 s).
- **Timers.** `Timer.every!` (tick n at start + n x ms on kind 18, late ticks skipped),
  `debounce!` (`io.latest!` plus a sleep), `monotonic!`. Throttle is a cookbook recipe.
- **Monkey mode.** `monkey SEED STEPS [MS]` in scripts and `--boink-monkey SEED STEPS` after each
  script: random `click`/`input`/`change`/`submit` on live elements with that handler, random
  data, the simulation clock moved 0 to MS ms, the usual checks after each, at most 10,000
  steps. The same events in every `--boink-seeds` run (the seeds vary same-time timer order).
  300 events after `search.test.txt` and `notes.txt` pass.
- **Release path B** (`zig build desktop-release [-Ddesktop]`, `scripts/package-desktop.sh`).
  Roc's x64glibc linking takes the platform's `inputs` in order: `["crt1.o", "libhost.a", app,
  "libSDL3.a", "libc_nonshared.a", "libm.so.6", "libpthread.so.0", "libdl.so.2", "libc.so.6"]`
  with no `output:` gives a dynamically linked PIE (Roc's lld). The C files are Zig's for glibc
  2.31 (taken from `zig cc --verbose`; 2.31 still has `libpthread`/`libdl`, both needed). The
  hosts are static libraries with `bundle_compiler_rt`, stripped, ReleaseSafe. Two findings:
  SDL's archive and Zig's crt files carry debug info (and the build machine's paths), and
  `roc build` has no strip option, so the script rebuilds those archives without debug
  sections (binutils; Zig's member paths need a small ar reader). Results: window executables
  9.6 MB, headless 2.2 MB, needing only libc/libm/libpthread/libdl; the SDK archive 6.0 MB; the
  notes app tarball 4.0 MB. **The smoke** (`desktop-release-smoke`, also in `ci.sh`) unpacks the
  SDK in a fresh folder, `roc build`s stdio, counter, notes and lines (headless flavor) there,
  runs stdio and lines with `--boink-run` (output, exit check), counter `--smoke`, checks no
  debug info and no build path, and with a display runs counter and notes in X11 windows.
  The checkout's platform stays path A (`output: Archive`); the script rewrites the target.
  **Not done:** URL bundles of the desktop platform (`roc bundle` with ~45 MB of host archives,
  a hosted URL and a clean container) — the SDK archive with relative paths is the release
  artifact for now; an AppImage.
- **Embedded assets: not done in the platform.** `Dvui.font_bytes`/`image_bytes` need area B's
  attribute and loaders (`windows.zig`, `widgets.zig`), and binary data is not a valid template
  attribute string (it would need base64 at view build). The app tarball ships `assets/` next
  to the binary instead: fonts are found there (2B), but **images are read from the working
  directory only** (`widgets.readFile`): for area B.
- **Small items.** `Http.max_bytes` (the pseudo header `boink-max-bytes`, never sent);
  `BOINK_CA_FILE` relative paths made absolute at the start with a clear line when unreadable
  (follow-up 8); the cookbook's `lookup` test exists and runs in `desktop-test-sched`, and
  `scripts/cookbook-files.py check` keeps the two cookbook blocks equal to the files (follow-up
  9); `SECURITY.md`; `scripts/api-check.sh [REF]` (`roc check` of REF's examples against the
  working tree, each also checked at REF as a baseline). **Finding:** against HEAD it reports
  `examples/desktop/widgets.roc` broken by this batch's typed `Dvui.icon` (area B): a breaking
  change to note in the CHANGELOG.
- **Decided not to do.** T3 (`pf.Sim`, typed Roc tests run by the simulation host): a typed test
  needs a second app entry point beside `init!`/`view` (a platform `requires` change that every
  app would carry) and assertion reporting from fibers; test scripts and monkey mode cover the
  ground, so it stays P3. File-system grants as handles (ranked item 17): no for now. Paths
  stay strings; a grant API needs handle types through every file call and choosers that return
  grants, and buys little before third-party packages exist; `Io.restrict` (by kind group)
  covers "this library must not touch files". The `on_window_focus`, `on_appearance` and
  `on_quit` subscriptions: view nodes in `walk.zig`/`loop.zig` (area B's files; B's own notes
  list `on_scheme` as open). The SDL chooser has no automated test (above).
- **Tests run** (all pass): `desktop-test-real` (fsprobe, the log file, the JSON trace, pureloop
  and the crash file, plus every earlier case), `desktop-test-sched` (notes at seeds 0 to 20 and
  both opts, the cookbook lookup, monkey runs in the runner tests), `desktop-test-net`,
  `desktop-test-engine`, `desktop-test` (notes with `--boink-seeds 0..5 --boink-monkey 3 200`),
  `desktop-check` (`tests/desktop/check.sh`), `desktop-test-window -Ddesktop`,
  `desktop-test-dvui -Ddesktop`, `zig build release`, `desktop-release-smoke -Ddesktop`.

### Phase 18 (part): Html task handlers

The block platform runs `Io` tasks, and `Html` has the desktop's task handlers and task nodes with
the same types: `on_click_run`, `on_click_latest`, `on_input_latest`, `on_submit_run`, `task`,
`task_of`, `load` (and a pure `on_submit`). `pf.Task`, WebSocket over the browser's and the engine
extraction are not part of it.

- **How it runs.** Core is unchanged in shape: `ctx.run!`/`ctx.latest!` and task nodes send a `Task`
  whose `Await` reaches `Io.call!` kind k as wait kind 100 + k (`Io.of_task`), and the runtime's
  existing JSPI task runner (`run_task`, `js_wait`) runs it. `Ctx.access!` is the new hosted
  `Host.access!(mode, write)` (`roc_access`): mode 0 applies the boxed write now through the env
  of the task's block (`applyReply`, the reply path) and refreshes, 1 keeps it as a `task` reply
  for the end (`defer!`, effect DEFER 16), 2 reads. The host knows the running task (`CUR_TASK`,
  set by `run_task` and restored after each wait), so the write needs no block argument, and the
  boxed write is `after_task`'s, so no new closure body is emitted.
- **Core change: `Ctx.access!` gives the env.** `access! : U32, Out.Reply(s) => (s, List(U64))`
  (was `List(U64), U32, Out.Reply(s) => s` with the env from `Await` kind 99). On the web every
  `js_wait` suspends, also when JS answers at once (checked in Chromium 156: a `Suspending`
  import that returns a value still resumes in a microtask), so the kind-99 call inside
  `write!`/`model!` let another task resumed in the same turn run between a `read!` and the
  `write!` after it (R1). Now a read or a write is one host call that does not suspend. The
  desktop's `access!` returns `(model, Host.env!(block))`; its `await_for` still answers kind 99,
  which core no longer asks. `tests/desktop/scripted/ctxtask.roc` follows the new shape.
- **Ownership and cancellation (5.1, R6, R7).** A task's owner is the block whose handler or task
  node started it (`CUR_OWNER`, set by `writeFrom`, so a handler in a `show` part is owned by the
  part), or for `io.run!` the owner of the starting task; `init!`'s tasks belong to the root. A
  task is canceled when its owner is freed (checked when it waits, writes or starts, and after
  each update by JS, which then aborts its wait) or by key. The key tables are in JS, one per
  anchor (the `Ctx` block: nearest item, keyed scope (`focus_keyed`'s until W6; gone since C1) or root): kind 17 takes a key, kind 12
  and `ctx.cancel!` (effect CANCEL now carries the handler's scope) cancel one. A canceled task's
  waits give status 2 (the fetch is aborted, the timer cleared), its writes and starts are dropped;
  a write that frees its own owner cancels it at that write. Defers apply at the end, last first,
  through `finish_task`, so they are dropped only when the env block is gone (R8).
- **Ops of task writes.** A task can write several times between two waits. `refreshAll` no longer
  empties the op list; JS empties it when it applied it (`stat_ops`, which `apply` calls), and runs
  `apply` after a task's next wait and at its end (`flush`). Task nodes ("task" subscriptions)
  start after the update that mounted them (`fire`).
- **Kinds on the web.** 1 HTTP (`fetch`; `boink-max-bytes` enforced, not sent), 2 sleep, 3 yield
  (a macrotask), 13 `when!` (woken after each update), 16 digest (Web Crypto; it waits) wait;
  5 now, 18 monotonic, 11 print (console), 12, 14 (task error: `app.taskErrors` and the console,
  no path), 15 exit (nothing), 17, 19 answer at once; 10 is end of input; any other kind is status
  3 `not on the web: kind k`.
- **Size** (`--opt=size`, bytes; HEAD 434261e, then this change; check host and release host):

  | App | check before | check after | +B | release before | release after | +B |
  |---|---|---|---|---|---|---|
  | counter | 78,791 | 79,087 | 296 | 52,810 | 53,034 | 224 |
  | todomvc | 127,172 | 127,472 | 300 | 97,290 | 97,514 | 224 |
  | subs | 96,730 | 97,034 | 304 | 68,518 | 68,750 | 232 |
  | debounce | 81,834 | 82,173 | 339 | 54,683 | 54,951 | 268 |
  | fetch | 101,043 | 101,464 | 421 | 76,752 | 77,100 | 348 |
  | tasks (`Await`) | 142,616 | 143,070 | 454 | 114,369 | 114,754 | 385 |
  | stress | 145,204 | 145,669 | 465 | 114,700 | 115,093 | 393 |
  | await (`Await`) | 101,730 | 102,196 | 466 | 73,438 | 73,831 | 393 |
  | search (new, uses them) | | 123,270 | | | 97,668 | |
  | counter + one `on_click_run` | | 87,125 | +8,038 | | 60,394 | +7,360 |

  An app that does not use the handlers pays the host's new code (`task_ctl`, the owner in
  `roc_task`, two words in `roc_wait`); `roc_access` and the core `Io` code are linked only when
  a task is started. A JS `js_io` import for the kinds that do not wait, the kind-99 env in Zig, a
  separate `ops_held`/`ops_release` pair of exports and the R9 snapshot were each tried and cut for
  size (an export with its function costs 60 to 130 B; `envOut` 187 B).
- **Deviations from the desktop rules.** R1: `now!`, `print!`, `cancel!`, `latest!` and the task
  error go through `js_wait` and resume in a microtask, so another task woken in the same turn can
  run there; reads and writes of the model do not. R9: no snapshot; a read in a task whose env
  block was freed gets no env, so a read through an `each` item crashes that (already canceled)
  task ("stale each index", reported as a task failure; its defers still apply). R13: no 8 ms
  budget; `yield!` always gives the turn. R15: no task limit or watchdog. R12: errors carry no
  path. The capture check of the check host is off while an `Io` task that touched the model runs
  (its saved stack can hold model parts legally).
- **Tests.** `packages/html` expects (handler shapes, render, task nodes in `TestHost.tasks()`);
  `tests/e2e/search_test.roc` on `examples/search_l3/app.roc` (pending writes before the task ends, task
  writes, latest-cancels-previous with an older slower response, an HTTP error status in the
  model, a form submit and a refused one, closing a panel cancels its task node and a running load
  (aborted at once, defer applied, no late write), reopening restarts the node, a task error
  reported, per-item tasks and removing an item while its task runs, `on_click_latest`); the
  dev server answers `/search` and `/signup`.

### Phase 18 (part 2): web Task, WebSocket

`pf.Task` and `pf.WebSocket` run on the block platform with the desktop's API, and the gaps that
"Phase 18 (part): Html task handlers" left in R1, R12 and R13 are closed, R9 and R15 in part.
Core and the desktop are unchanged.

- **`pf.Task`** (`platforms/web/Task.roc`) is the desktop module with four host calls
  swapped: a child is `Host.spawn!` (`roc_spawn`, a new hosted function linked only by apps that
  import `Task`), which keeps the boxed child as a task (`task_fn`) with its parent's block and
  owner and pushes effect SPAWN 17 (id, parent); `await!` waits with wait kind 160 (join: 3
  done, 2 not) and takes the result thunk with `Host.take!` (`roc_take`, one more reference);
  `first_of!` is `Io` kind 61 (the ids as text), `scope!` kinds 62 (open, does not wait) and 63
  (close, waits). The same erased-child workaround as the desktop (`Box.box(child!)`).
- **The tree is in JS** (`runtime.js`, "direct-style tasks"). A task has scopes: its body, then
  each open `Task.scope!`; a scope holds its spawned children, its WebSocket connections and its
  defers. Reading the effect queue files SPAWN and DEFER into the scope that is current at that
  moment (`drainEffects`, `fileEffect`), and kinds 60 to 63 read the queue before they act, so a
  spawn or a defer made just before a `scope!` opens or closes lands in the right scope. A scope
  ends (kind 63, or every scope of a task when it ends, however it ends) by canceling its
  children that still run, waiting for them, dropping their results (`drop_reply`), closing its
  connections, then applying its defers last first: the desktop order. A root task's write
  applies after its scopes closed. Cancel (a key, a scope end, a race loser, a timeout) runs down
  the tree (R6); a freed owner cancels a whole tree at once, since children share the root's
  owner. A child's result stays under its id until its scope closes, so `await!` works any
  number of times. A canceled task spawns nothing (`roc_spawn` gives NONE, which joins as
  canceled).
- **Crash** (R14): a trap in a child cancels its tree from the root, so its ancestors unwind
  through `Canceled` and their defers apply (the desktop abandons the ancestors; here they run on
  to their next `?`). The crash message (the check host logs it) and the path go to
  `app.taskFailures`.
- **`pf.WebSocket`** (`platforms/web/WebSocket.roc`) has the desktop's types (`Conn`,
  `Errors`, `Error`, `connect!`, `connector`, `ops`) over `Host.wait!` kinds 120 to 128, with the
  answer unpacked as `Io.of_task` does. The runtime keeps a queue of whole messages per
  connection (`sockets`); `receive!` and `receive_within!` wait (a canceled or timed-out receive
  leaves the message queued); `send!`, `close!` and `buffered_amount!` do not wait and also work
  in handlers (`js_io` with no task). A connection belongs to the current scope of the task that
  opened it and closes when the scope ends. What a browser cannot do: Ping and Pong
  (`ping!`/`pong!` give `Network("not in a browser: ping")`; `ops` has no `Ping`/`Pong` fields,
  as roc-websocket's adapters leave out what they cannot do); a close code other than 1000 or
  3000 to 4999 (`InvalidClose`), so a scope end closes with 1000 "scope ended", not 1001; extra
  request headers; a reason for a failed connect (always `Network("connect failed")`, never
  `Refused`). The message limit (`max_message`, 16 MiB) is checked on arrival: a longer message
  closes the connection and `receive!` gives `Closed({ code: 1009, by: Us, clean: False })`, as
  roc-websocket's own client. A relative URL is resolved against the page, `http(s):` as `ws(s):`.
- **R1.** The `Io` kinds that do not wait (0, 5, 10, 11, 12, 14, 15, 17, 18, 19, 21, 22, 25, 28,
  62; `NO_WAIT` in host.zig) go through a second import, `js_io`, a plain function, so the task
  does not suspend: no other task runs between a `read!` and a `write!` around a `now!` or a
  `print!`. The previous note cut `js_io` for size; as a branch in `roc_wait` it costs an app that
  runs tasks about 250 B and an app without tasks nothing (`roc_wait` is not linked there).
- **R9, in part.** A canceled task that reads through an `each` item that is gone still traps
  in Roc ("stale each index": the zoom of its read, and of its write, resolves the index), but
  the runtime now ends such a task quietly, as if that read had been its last wait: its defers
  apply, nothing goes to `app.taskErrors`/`taskFailures`, a console warning names it, and its
  heap leaks (the check host then keeps the capture check off, since the leak can hold model
  parts). A trap in a task that was not canceled is a crash as before. The desktop's snapshot
  (the part as it was) was built and measured (`.tmp/phase18b/host-with-r9-snapshot.diff`):
  every write keeps the model from before it while item tasks run, notes each task's env, and
  freezes both when the write frees the task's block. Its cost at `--opt=size`: +155 B (check)
  and +223 B (release) for every app, also with no task (hooks in `keepBefore`, `dropBefore` and
  `task_ctl`, reached through a function pointer that must be read as volatile: else LLVM calls
  the hook directly and every app links the snapshot code, +850 B), and about +1.4 KB more for
  every app that runs a task (`search` +1,790 B, `tasks` +1,650 B, `stress` +1,429 B: the
  snapshot code and the model's drop glue, which no other path links). That breaks the 0.5 KB
  budget for apps with tasks that do not import `pf.Task`, so it was cut.
- **R12.** Paths: a task node's name (its `"task"` subscription argument), or the key a task
  took, joined to its starter's path; a child is `<parent> > spawn`. Effect TASK 15 carries the
  starter. Errors go to `app.taskFailures` as `path: error` and the console; `app.taskErrors`
  keeps the bare errors.
- **R13.** `yield!` returns at once while the turn (a macrotask) has spent less than 8 ms on task
  work, else after a macrotask (the frame can render). JS only.
- **R15.** At most 10,000 live tasks (a start above it is canceled at once). The watchdog in
  waits: a canceled task that waits 100 more times is abandoned (it is never resumed, its
  defers apply, its saved stack and heap leak, `app.waiting()` keeps counting it). The 100 ms
  part of the watchdog and the busy detector are not possible: JS cannot preempt a running task.
- **Fix: `when!`** woke only after an update with DOM ops, so a task's write that changed no DOM
  never woke it. A task write now pushes effect WROTE 18, which makes the next flush an update.
- **Deviations from the desktop rules that remain.** R9 (a stale read ends the canceled task
  instead of giving the old part); R14 (ancestors of a crashed child are
  canceled, not abandoned); R15 (no time watchdog, no busy detector); WebSocket (no Ping/Pong,
  close codes, no headers, no `Refused`); R2: a scope end closes connections with 1000. The
  rest of the previous note's list (R1, R12, R13) is closed; R9 is closed in part (above).
- **Tests.** `tests/e2e/structured_test.roc` on `examples/structured_l3/app.roc` (22 checks: `all!` in
  order with parts as they arrive and in parallel, `all!` with a failing child, `race!`,
  `timeout!` both ways, nested `spawn!`/`await!` and awaiting twice, a supervisor task node whose
  scope ends its own child, closing the panel cancels the supervisor and its children with their
  defers, `latest!` cancels the old task's child, no late write from any canceled task, a crash
  in a child cancels its tree and reports `task > spawn: child crashed`, R1 (fifty tasks woken by
  one write, no lost update; fails with `now!`/`print!` back on `js_wait`), R13 (2000 yields
  fast), R15 (a task that ignores `Canceled` is abandoned), R9 (a task in a removed row that
  reads after its cancel ends quietly; it was reported as "stale each index" before), no tasks left, the render law);
  `tests/e2e/sockets_l3_test.roc` on `examples/sockets_l3/app.roc` (13 echo steps: text, binary, buffered,
  `receive_within!` timeout, ping, invalid close, server close 4001 with its closure twice, a
  send after it, the 1009 limit, a failed connect, `Io.restrict` without `net`; the server log;
  a panel's connection used by a handler's `send!`, closed with 1000 "scope ended" when the panel
  closes; a `Task.scope!` that closes its connection when it returns; nothing left open);
  `tests/e2e/chat_l3_test.roc` on `examples/chat_l3/app.roc` (history and two sockets at once, typing over
  the presence socket and its 3 s timer, a send from a submit handler broadcast back, a server
  kick and the reconnect, a send after it). `platforms/web/WebSocket.roc` expects
  (answer decoding). The dev server speaks WebSocket by hand (no npm package): `/ws/echo`,
  `/ws/chat`, `/ws/presence`, `/ws/log`, `/ws/kick`, `/api/history`.
- **Same source on both platforms.** The task code of `examples/chat_l3/app.roc` is
  `examples/desktop/chat.roc`'s, byte for byte from `keep_open!` to `typed!`; the app header
  (the platform), `init!` (no command line: the page's own server) and the view (`Html`, not
  `Dvui`) differ, so the file itself does not build for the desktop.
- **Size** (`--opt=size`, bytes; HEAD 8d5430a, then this change; check host and release host;
  `.tmp/phase18b/sizes/`):

  | App | check before | check after | +B | release before | release after | +B |
  |---|---|---|---|---|---|---|
  | counter | 79,087 | 79,076 | -11 | 53,034 | 53,034 | 0 |
  | todomvc | 127,531 | 127,520 | -11 | 97,574 | 97,574 | 0 |
  | subs | 97,122 | 97,111 | -11 | 68,837 | 68,837 | 0 |
  | debounce | 82,173 | 82,162 | -11 | 54,951 | 54,951 | 0 |
  | fetch | 101,464 | 101,471 | 7 | 77,100 | 77,118 | 18 |
  | stress | 145,893 | 145,917 | 24 | 115,321 | 115,356 | 35 |
  | tasks (`Await`) | 143,165 | 143,404 | 239 | 114,849 | 115,097 | 248 |
  | await (`Await`) | 102,289 | 102,528 | 239 | 73,925 | 74,173 | 248 |
  | search (`Io` handlers) | 123,370 | 123,617 | 247 | 97,768 | 98,024 | 256 |
  | structured (new, `pf.Task`) | | 170,926 | | | 142,051 | |
  | sockets (new, `pf.WebSocket`) | | 121,940 | | | 96,435 | |
  | chat (new, both) | | 124,184 | | | 101,896 | |

  An app without tasks pays nothing (the check host's -11 B is `abortTask` no longer calling
  `endIo`). An app that runs tasks pays the `js_io` branch in `roc_wait` and the new import, the
  starter word in `roc_task` and the WROTE effect (about 250 B). `roc_spawn`, `roc_take` and the
  `Task`/`WebSocket` Roc code link only into apps that import them. `runtime.js` grows by about
  12.5 KB of source (unminified): the task tree, the WebSocket runtime and the rules.

### Phase 18 (part 3): shared engine

The desktop engine was a fork of the block host's (phase 7). Now both hosts build one source,
`hostlib/engine/`, behind comptime parameters, with no change in the web hosts' code size.

- **Files.** New `hostlib/engine/`: `engine.zig` (`Engine(H)`: templates and switch branches,
  blocks and handles, the env, mount, refresh, keyed reconcile, gates with the wide gate, the
  hints, the debug check with its broken-promise lines, `runActs` (dispatch), `writeFrom`,
  `refreshAll`), `compile.zig` (one compiler, `Options.output` `.html` or `.tree`, `gates`),
  `keyed.zig` (moved from `platforms/web/host/`), `lis.zig` (moved from `hostlib/`;
  `hostlib.lis` is still exported for the Joy host), `root.zig`, and the compiler tests
  `compile_html_test.zig` and `compile_tree_test.zig` (the two hosts' tests, moved unchanged but
  for imports and the `Compiler(...)` options). Deleted: `platforms/web/host/{compile,keyed}.zig`,
  `platforms/desktop/host/engine/{compile,keyed,lis}.zig`. `platforms/web/host/host.zig`
  keeps its effects, replies, JSPI tasks, the model before a gated write and the capture check, and
  gives the engine its parameters (`Web`); `platforms/desktop/host/engine/engine.zig` is the desktop's
  `Engine(Sink)` around the shared core (`Core`): the Roc ABI of `roc.zig`, the sink calls, R9's
  `KEEP_BEFORE` and `GATE_OK`, the scheduler's API (task writes, anchors, envs, `on_free`), report
  printing, misplaced item actions, `deinit`.
- **Parameters** (the doc comment of `hostlib/engine/engine.zig`): the Roc types and helpers (the
  model is a `usize` on wasm32 and a box natively), errors, options (`gates`, `debug`,
  `check_default`, `style_groups`, `mount_writes_false`, the words of three broken-promise lines,
  which differ between the hosts), output calls and hooks. The web hooks are `inline` and the
  desktop ones that do nothing are empty, so neither host carries the other's code.
- **Size: 0 B of code.** The rule that made it so: a hook gets the block index and reads
  `blk`/`handleOf`/`firstNode`/`lastNode` itself, so the op stream's pushes stay in the order of the
  old code (passing computed values moved loads before the `ops.op` call: +3 to +12 B in
  `runHole`, `mountBlock`, `freeBlock`, `removeBlock`, `callDiff`). The handler grouping of the
  compiler is written once inside the one `element` function (as a separate function, even
  `inline`, LLVM laid it out differently: +5 B in `node`); `runActs` is `inline` (+3 B in the check
  hosts' `runAct` otherwise). Checked per function on the host objects (code and data sections equal
  in all four flavours), then on the apps. The objects themselves grow 2.3 to 3.0 KB: only the
  linking metadata (longer symbol names), which the app link drops.

  `--opt=size`, bytes; HEAD b563177, then this change; `.tmp/engine-x/sizes/{before,after}.txt`:

  | App | check before | after | release before | after |
  |---|---|---|---|---|
  | counter | 79,076 | 79,075 | 53,034 | 53,033 |
  | todomvc | 127,520 | 127,519 | 97,574 | 97,573 |
  | gates (gates flavour) | 95,422 | 95,421 | 66,949 | 66,948 |
  | counter on the gates flavour | 81,536 | 81,535 | 54,970 | 54,969 |
  | todomvc on the gates flavour | 129,981 | 129,980 | 99,510 | 99,509 |
  | structured | 170,926 | 170,925 | 142,051 | 142,050 |
  | review | 167,496 | 167,495 | 136,070 | 136,069 |

  Every one of the 29 web apps (and the two extra gates-flavour builds) is 1 B smaller on both
  hosts: the code section, one LEB of a relocated constant; nothing else changed.
- **Desktop behaviour.** The desktop now runs the web's code where they differed only in form:
  `gateSkip` marks a skipped block also with `CHECK` off (it is only read by `verify`, which runs
  only with `CHECK`), duplicate keys are checked inside `dbgKeys`, numbers in report lines come from
  `numText`, a mount drops the keys before calling the watched hole of an `each_sel`, `writeFrom` is
  `noinline`. No golden or script changed.
- **Not shared:** the write paths around the engine (web: `keepBefore`/`dropBefore`, replies,
  `roc_access`, task stacks; desktop: `KEEP_BEFORE`, task writes in two halves, `taskAnchor`,
  `envOf`), the entry points (`start`, the `dispatch`/`fire` wrappers), the web's capture check and
  the desktop's report printing and `deinit`. They read and write different state on each platform.
- **Build.** The web hosts get the engine through `hostlib` (`lib.engine`). The desktop builds it
  as module `boink_engine` (added in `addTls`, which every desktop host module calls; the target is the
  host's); `desktop-test-engine` runs its tests as `engine-unit-shared`, then `props` and `tree`.
  `zig build test` runs them in `hostlib`'s test (the separate `compile.zig` and `keyed.zig` test
  binaries are gone).
- **Lines.** Before: web `host.zig` 2,240, `compile.zig` 622, `keyed.zig` 175, `hostlib/lis.zig` 59;
  desktop `engine.zig` 1,275, `compile.zig` 478, `keyed.zig` 176, `lis.zig` 60: 5,085. After:
  `hostlib/engine/` 2,364 (of which tests 448), web `host.zig` 1,416, desktop `engine.zig` 505: 4,285
  (-800; the engine logic, about 1,000 lines, is now in one place).
- **Tests.** `zig build test` passes. The full `scripts/ci.sh` (`CI_TIMEOUT=600`) passes all 17 steps,
  including `e2e-web` and every desktop suite; `fmt` stays advisory, as before. Results are in
  `.tmp/engine-x/ci.tsv`. The shared engine's unit tests are 29: HTML compiler 13, tree compiler 6,
  keyed 6, LIS 4.

### Desktop: embedded assets, accessibility

The user's two requests: an app's images and fonts come from bytes compiled into it (the
platform does not load UI assets from the file system), and accessibility through AccessKit.

- **Asset type.** `packages/dvui/Asset.roc`: `Asset :: { name : Str, bytes : List(U8) }` with
  `from_bytes`, `name`, `bytes`; `is_eq` compares names (a name is the identity) and
  `to_inspect` prints the name and size, not the bytes (a model may hold an asset, and test
  scripts' `expect model` reads `Str.inspect`). The bytes come from Roc's compile-time file
  import, `import "assets/logo.png" as logo_png : List(U8)` (checked with tools/roc/roc; a path
  may leave the app's folder).
- **How bytes reach the host: a hosted registration, not the view.** Holes and attributes are
  strings, and binary data would need base64 in the view (built and lowered at every start, the
  bytes copied into template strings). Instead the app hands its assets to the platform once:
  `pf.Desktop.add_assets!(List(a)) where [a.name : a -> Str, a.bytes : a -> List(U8)]` calls
  `Host.call!` kind 48 per asset (`text` the name, `body` the bytes). The host copies the bytes
  once into `platforms/desktop/host/assets.zig` (a name -> bytes table, main thread). Kind 48 is
  handled before the scheduler checks, so it works in `init!` (no task yet), in a task, and in
  every host mode (record, simulation, real). The view carries only the name:
  `Dvui.image(asset, props)` is `<image src=NAME>`, `font_face(family, asset)` is
  `font_face="FAMILY\tNAME[\tVARIANT]"`. The where clause keeps the platform from depending on
  `packages/dvui` (no third package in the platform header; the release script needs no new
  rewrite). Considered and not taken: a `requires` field (`assets : List(Asset)`), which every
  one of the 56 desktop apps would have to define, also the ones without images; assets in
  `init!`'s return (changes the app contract); base64 attributes (the cost above).
- **Host.** `widgets.imageBytes(w, name)` (now `pub`) looks the name up in the table; a missing
  name is one check line per name ("no asset ... add it with Desktop.add_assets! in init!") and
  a spacer. Fonts: `windows.loadFace` copies the asset into the window's font database (DVUI
  frees its copy with the window). Deleted: `widgets.readFile`, `windows.readPath`/`readFont`
  (the working-directory and next-to-the-executable lookups). An asset added again replaces the
  bytes (new address: DVUI's texture cache, keyed by pointer and length, makes a new texture).
  A font_face that failed (asset not added yet) is not retried in that window.
- **Model-dependent images (`image_of`, another agent's item).** Use the same table: the hole
  returns an asset's name (`|m| m.photo.name()`, or `Asset` values in the model, compared by
  name), and a task that downloads a picture adds it with `Desktop.add_assets!` (or `Host.call!`
  kind 48) before writing the name into the model; `widgets.imageBytes` is the lookup.
- **Migrations.** `examples/desktop/widgets.roc`, `tests/desktop/apps/{controls,extras}.roc`
  (`examples/desktop/assets/dot.png`), `tests/desktop/apps/{layout,windows}.roc` (DVUI's Hack
  fonts, imported from `zig-pkg/dvui-<hash>/src/fonts/hack/`: these test apps build only with
  `-Ddesktop`, which fetches DVUI there; a DVUI bump changes the path, a compile error that names
  it). The test steps no longer run those apps in DVUI's `src/fonts` (desktop-test-dvui) and the
  window runs of `windows` and `widgets` run from `/` (`tests/desktop/window/run.sh`, whose
  FONTS argument is gone). `scripts/package-desktop.sh app` ships no `assets/` folder; the SDK
  still carries `examples/assets/` (source for the examples' imports, not read at run time). The
  release smoke builds `widgets` from the SDK, moves `examples/assets` away and runs it from `/`
  in a window: no check line, and dot.png's orange is in the screenshot.
- **AccessKit.** `-Daccesskit` (default true; `accessKitOn` in build.zig, read by the window
  host and `desktop-release`) builds DVUI with `.accesskit = .static`. DVUI's module links
  AccessKit's prebuilt `libaccesskit.a` (accesskit-c 0.23.0, DVUI's lazy dependency), but our
  host is a static library, so the final link adds it (`accessKitLib`) with `-lunwind` (Zig's
  libunwind: AccessKit is Rust). DVUI does the rest: the SDL3 backend opens the window hidden and
  shows it after the adapter is made in the first `Window.begin`; the adapter is dormant until an
  assistive technology is announced on the a11y bus, then DVUI builds the tree each frame. The
  DVUI testing backend never has AccessKit, so `desktop-test-dvui` is unchanged.
- **Our widgets over AT-SPI** (`tests/desktop/a11y/atspi.py` against `tests/desktop/apps/a11y.roc`,
  run from `/`): frame named by the window title (new: `st.win.wd.options.label` in `loop.zig`,
  the child OS windows' in `windows.zig`), push buttons named by their text or `a11y` (an
  icon-only button), entry with its text and `focused` (autofocus), check box `checked`, slider
  (value 0.4: DVUI reports the fraction 0..1, not the app's 0..100; setting a value through AT-SPI
  goes through DVUI's text event, so the fraction scale stays), radio buttons in a panel named by
  the group's `a11y` (new: the name moved from our outer box, which has no role, to DVUI's radio
  group), combo box (`select`) named by `a11y` with the selected option as its child label, image
  named by `a11y`, page tab list with page tabs (`selected`), modal dialog named by `a11y`
  (`modal`, `focused`). Actions: Save and then the dialog's OK pressed through AT-SPI's Action
  interface reach the app (AccessKit's click becomes a DVUI pointer press and release). The
  script turns on `org.a11y.Status.IsEnabled` for the run when it was off and restores it; it
  exits 77 (a skip) without a session bus, display, a11y bus or python3-gi Atspi.
  Not done: the tab content is not wrapped in a `tab_panel` node (it would add a box to the
  layout goldens); a `table` is DVUI's grid (roles `grid`, `row`, `grid_cell`), not checked here;
  lists (`each`) are plain groups.
- **Size.** counter, window host, stripped: 9,635,264 B without AccessKit, 11,507,144 B with it
  (+1,871,880 B, +19 %); no new shared library (`NEEDED` stays libm, libc, ld-linux). In the SDK,
  `libaccesskit.a` is 44 MB as shipped by accesskit-c and 7.6 MB after `strip --strip-debug`
  (1.6 MB gzipped); the script strips it, and Zig's `libunwind.a` (`strip_archive`: the smoke's
  no-debug-info check caught 37 KB of it). SDK archive 6.0 MB -> 7.6 MB; a path-B counter 12 MB.
- **Tests** (run in an isolated worktree of HEAD 0cc1a02 plus this change only, since other agents
  were editing the same host files): `roc test packages/dvui` (105), `tests/desktop/check.sh`
  (16 examples check and build, typing cases), `desktop-test-dvui -Ddesktop` (all 30 runs; the
  Hack goldens unchanged; new in `controls.txt`: an image of an asset never added gives exactly
  its check line), `desktop-test-window -Ddesktop` (all runs, `windows` and `widgets` from `/`,
  and the AT-SPI check), `desktop-release-smoke -Ddesktop` (all passed: path-B builds link
  AccessKit, `widgets` from `/` without `examples/assets` shows dot.png: 160 pixels of its
  orange), `zig test platforms/desktop/host/assets.zig`.

### Desktop: Wayland decorations

The request: release apps get proper window decorations on GNOME Wayland, without system libdecor
plugin requirements beyond what is reasonable. Before this, the host ran on X11 through XWayland on
GNOME, because the libdecor GTK plugin aborted and no cairo plugin was available (Phase 14, "Video").

**Diagnosis of the GTK plugin abort (option b).** The abort is not caused by our process (no thread,
fiber or sigaltstack problem). The agents' shells and the tests run from VS Code's snap, which exports
`GSETTINGS_SCHEMA_DIR=$HOME/snap/code/<rev>/.local/share/glib-2.0/schemas` and puts the snap's own
`share` directories first in `XDG_DATA_DIRS`. Those GSettings schemas are older than the system's GTK
3.24.52 (Ubuntu 26.04, GNOME 50). Their `org.gnome.desktop.interface` has no `font-antialiasing`, so
GTK falls back to `org.gnome.settings-daemon.plugins.xsettings antialiasing`. gnome-settings-daemon 50
removed that key, and `g_settings_get_enum` aborts. Evidence: `python3 -c 'gi ... Gtk.Settings.get_default()'`
aborts with the same `GLib-GIO-ERROR` from that shell. With `GSETTINGS_SCHEMA_DIR` unset and
`XDG_DATA_DIRS` set back to `$XDG_DATA_DIRS_VSCODE_SNAP_ORIG`, both the Python check and the counter
with the system's `libdecor-gtk.so` run (the counter shows GTK's title bar until its timeout). A user who
starts the app from the desktop or from a normal terminal never hits this.

**Options.**

| Option | For | Against |
|---|---|---|
| (a) Ship libdecor and its cairo plugin | Works with any compositor that has no xdg-decoration | libdecor-0.so plus the plugin, linked against cairo, pango, glib and fontconfig. Either we vendor them (megabytes, a large C build) or we take them as system libraries at run time and fetch their headers at build time. The cairo plugin looks foreign on GNOME and does not follow the app's theme |
| (b) Fix the GTK plugin abort, use the system's plugin | Native GNOME look | Needs `libdecor-0-0` and `libdecor-0-plugin-1-gtk` on the user's system, which a minimal GNOME install may lack. Loads GTK 3 into the process. Follows the GTK theme, not the app's (an app with its own light or dark theme gets a mismatched bar). The snap environment must be repaired first |
| (c) Draw the decorations in DVUI | No dependency. One look on every system. The bar uses the window's own theme, light or dark, and follows `theme_auto`. Child OS windows get it for free. SDL3 has everything for move and resize (`SDL_SetWindowHitTest` turns into `xdg_toplevel.move` and `resize`; `SDL_ShowWindowSystemMenu`; minimize, maximize) | Our code (about 450 lines). No drop shadow, and resizing happens on a 5 px band inside the window, because SDL gives no way to set `xdg_surface.set_window_geometry` for an invisible margin. Double-click to maximize is impossible: SDL swallows the press that starts a move |
| (d) xdg-decoration (server side) first | The compositor's own decorations on KDE, wlroots compositors, Hyprland and COSMIC, with no code | GNOME and Weston do not offer it, so it needs one of (a) to (c) as the fallback |

**Choice: (d), falling back to (c). (b) stays available on request, with the snap environment repaired.**
SDL already implements (d) when libdecor is not loaded. DVUI's `initSDL` sets
`SDL_VIDEO_WAYLAND_PREFER_LIBDECOR=1`, which would make libdecor draw even over a compositor that
offers server-side decorations. So the host sets `SDL_VIDEO_WAYLAND_ALLOW_LIBDECOR=0` unless libdecor
is asked for. (c) is the only option that meets "no system plugin" and "the theme follows the app".

**Implementation (`platforms/desktop/host/decor.zig`, new).**
- `chooseVideo` (called by `loop.zig` before SDL starts, replacing the old video selection):
  - Driver: a user's `SDL_VIDEO_DRIVER` is kept. `BOINK_VIDEO=x11|wayland` picks one. Otherwise
    Wayland when `WAYLAND_DISPLAY` is set, else X11. XWayland is no longer the default on GNOME.
  - Decorations on Wayland, in this order:
    1. `BOINK_DECOR=none|app` when set.
    2. libdecor when asked for (`BOINK_DECOR=libdecor`, `LIBDECOR_PLUGIN_DIR` set, or a plugin
       directory in `BOINK_LIBDECOR_DIR` or `libdecor/` next to the binary, as before). In this mode
       the host first restores every `NAME` that has a `NAME_VSCODE_SNAP_ORIG` (empty means unset).
    3. `BOINK_DECOR=server`.
    4. Otherwise a probe: one short connection of its own (libwayland-client loaded with `dlopen`,
       as SDL loads it; `wl_display.get_registry` through `wl_proxy_marshal_array_flags`; one
       roundtrip) looks for `zxdg_decoration_manager_v1`. If it is there, `server`; if not, `app`.
       If there is no connection at all and `DISPLAY` is set, X11.
  - The log line says what was picked, e.g. `video wayland (decorations: app, no xdg-decoration)`.
- `app` mode:
  - `walk.zig`'s `.window` branch calls `decor.begin(h, title)` and `decor.end` around the window
    node's content. Every OS window passes there (main and child), so child windows are decorated
    with no extra code.
  - `begin` opens a vertical box over the window with a 1 px frame, then an overlay bar, `BAR_H` =
    36 logical px. The title is bold and centered, ellipsizes, and dims when the window is not
    focused. Three round 24 px buttons sit on the right, drawn with `Path` strokes and filled with
    the theme's `control` colors: minimize, maximize or restore, close. Each button has a DVUI tag
    `decor_<button>`, an accessible label, and `tab_index = 0` (not a Tab stop).
  - The bar uses the window's current DVUI theme: the main window's tokens, or the child window's
    own theme in `windows.walkChild`.
  - When maximized, the frame and the resize band go away. In fullscreen there is no bar.
- Hit test:
  - Each decorated SDL window gets a slot (window id, bar height, left edge of the buttons, in
    logical px) and `SDL_SetWindowHitTest`. The window is also made borderless
    (`SDL_SetWindowBordered(false)`). That is a no-op on GNOME, but over an xdg-decoration
    compositor SDL then asks for client-side mode, and on X11 the window manager's frame goes.
  - `decor.hit` is pure (unit `test hit`): a 5 px resize band with 15 px corners (not when
    maximized, fullscreen or not resizable), `draggable` over the bar left of the buttons, else
    `normal`.
  - A right click on the bar opens `SDL_ShowWindowSystemMenu`.
- Close sends `SDL_EVENT_WINDOW_CLOSE_REQUESTED` for that window, the same event the compositor's
  close makes. So the existing rules apply unchanged: the main window's `on_close` decides; a child's
  open flag leads to its `close` record; a child without `on_close` stays open with a check line.
- Size: the `size` and `min_size` props stay the content's size. `decor.grow` adds the bar and the
  frame (2 px wide, `BAR_H + 2` high) to the main window in `loop.zig` and to child windows in
  `windows.zig`.
- On DVUI's testing backend `decor` compiles to nothing (`dvui.backend.kind != .sdl3`), so the
  `desktop-test-dvui` goldens are unchanged.

**Window driver lines (`loop.zig`).**
- `decor minimize|maximize|close [SEL]` clicks the button through DVUI's events at its tag rect.
  It is not an event step: a close arrives one frame later through SDL, so follow it with
  `until ... expect`.
- `expect decor MODE` checks which mode was picked.
- `expect maximized true|false [SEL]` checks the window's maximized state (SDL flags).
- `expect hit X Y RESULT [SEL]` checks SDL's hit test at a window point (logical px; negative
  values count from the far edge).

**Tests.**
- `desktop-test-window` has a new run, `windows-wayland` (`tests/desktop/window/windows-wayland.txt`,
  with a golden `.dispatch`). It runs when `WAYLAND_DISPLAY` is set, with `BOINK_DECOR=app` so that a
  compositor with server-side decorations also runs it. It covers: the bar in light and dark;
  hit-test points (bar, content, button, the four edges); a child window's bar and hit test; the
  child's bar close going through its `on_close`; maximize on the real compositor (`until 3000
  expect maximized true`), the band gone while maximized, then restore; the main bar's close
  counted by `on_close`; minimize last. `counter-wayland` now runs with the automatic choice.
- `desktop-release-smoke` runs the prebuilt, stripped counter natively on Wayland with the bar:
  hit test, maximize, and close ending the app.
- Screenshots: `.tmp/screens/decor-light.png`, `decor-dark.png`, `decor-child.png`,
  `decor-maximized.png`, `decor-hidpi.png`, `decor-counter.png`.

**Real input and the guided check (follow-up).**
- **The window event log.** `BOINK_LOG_WINDOW=1` (`decor.installLog`, an SDL event watch installed
  in `loop.zig`) prints window and pointer events as `[win]` lines: `mode`, `size` at a window's
  first frame, and `decor` with the bar's height and button centers whenever they change. Both
  checks below read this log, not the app's state.
- **Automated with real input: `tests/desktop/window/realinput.py`, opt-in only.**
  - There is no xdotool, ydotool or nested compositor here, and on Wayland an app cannot inject
    input. A libei or RemoteDesktop portal session would need interactive consent.
  - `/dev/uinput` is writable by the session user through logind's ACL, so a virtual relative
    mouse drives the real compositor without root.
  - On Wayland an app does not know where its window is. So the driver waits for the user to put
    the pointer into the window (that is also the consent), then steers in a closed loop on the
    `motion` lines. Pointer acceleration does not matter.
  - Checks: move (the press on the bar does not reach the app, and the pointer ends at the same
    window point; on X11 also `moved`), resize (`resized`, larger), maximize (`maximized`),
    minimize (`minimized`, and the pointer no longer reaches the window).
  - Restore is not driven: after it the pointer is outside the restored window. The scripted
    `decor maximize` run covers restore on the real compositor.
  - Safety: it presses only with the focus and the pointer at the target, aborts on `leave` or
    `blur`, uses small steps, and only the left button, never a key. On every exit path it releases
    the button and destroys the device, and a 90 s alarm bounds the run.
  - `run.sh` runs it only with `BOINK_REAL_INPUT=1` and a Wayland display, so never by default or in
    `ci.sh`. It has not been run on the live session: the user may be working there. `--dry-run`
    runs the same steps against a simulated compositor (acceleration, move and resize grabs,
    buttons) and prints the planned events.
  - The dry run found a real ordering bug: after restore the pointer is outside the window. A
    negative dry run with a compositor that ignores the hit test fails at "move".
  - `desktop-test-window` runs the dry run every time.
- **Manual: `tests/desktop/manual/decor.sh [wayland|x11|server|libdecor] [--exe PATH]`**, about a
  minute.
  - It builds the counter unless `--exe` is given, and runs it with `BOINK_LOG_WINDOW=1`.
  - Five steps, one instruction at a time, each checked from the events within 30 s: drag the
    bar, resize, minimize and bring the window back from the dock, maximize and restore, close
    (`close`, exit code 0).
  - It prints PASS or FAIL per step and a summary; the exit code is 1 on any failure.
  - A Wayland move counts when the compositor's grab is seen (the press is not delivered; the
    pointer leaves and comes back at the same window point). Whether mutter sends exactly that
    leave and enter is not verified here. Otherwise the script asks the user to confirm.
  - `decor_check.py --replay` self-tests the checks on `tests/desktop/manual/decor-replay.log`.
    Its maximize, restore, minimize and close lines are real, from this GNOME session through the
    `decor` lines; the move, resize and back-from-dock parts are made up and marked so. Every
    `desktop-test-window` run checks it; a log stripped of the events fails all five steps.

**Verified and inferred.**
- Verified on this machine (Ubuntu 26.04, GNOME Shell 50.1, Wayland, AMD Radeon 890M):
  - The automatic choice is `app`. Mutter offers no xdg-decoration.
  - Bar, theme (light, dark, a child window's own dark theme), title, maximize and restore, and
    close through `on_close` for the main and a child window all work.
  - The hit-test results are right. Move and resize by hand are not scripted: they need a real
    pointer grab. SDL's code path for them is the one checked here (`Wayland_ProcessHitTest` →
    `xdg_toplevel_move` and `resize`).
  - Minimize: the request goes out; the script cannot observe it (xdg-shell has no minimized state).
  - `BOINK_SCALE=2`: the bar scales and the hit test follows (`expect hit` passes).
  - libdecor's GTK plugin works once the snap environment is restored (`BOINK_DECOR=libdecor`: the
    run passes, no abort).
- Not available here, so inferred from SDL's source:
  - KDE Plasma, sway, labwc, Hyprland, COSMIC: they offer `zxdg_decoration_manager_v1`, so the
    probe gives `server` and SDL asks for server-side mode. A compositor that answers
    `client_side` anyway gives an undecorated window, because SDL falls back only to libdecor;
    `BOINK_DECOR=app` fixes that.
  - Weston has no xdg-decoration, so it gets `app`, as GNOME does.
  - No nested compositor (weston, mutter) is installed. The real GNOME session was used.
- A real HiDPI display (natural scale 2) was not available. The rects come from DVUI in physical
  pixels and are divided by the natural scale for SDL, so the logic is the same.

**Size.** The stripped release host `libhost.a` grows by 32,312 bytes (7,705,486 → 7,737,798). No new
dependency, no new `DT_NEEDED`; libwayland-client is `dlopen`ed only for the probe.

**Deviations and limits.**
- Wayland is now the default on GNOME (before: XWayland).
- Double-click on the bar does not maximize. Use the maximize button, or the window menu (right
  click).
- The bar always shows minimize, maximize and close. GNOME's `button-layout` setting is not read.
- There is no shadow, and the resize band is inside the window.
- In a very narrow window, or with `BOINK_SCALE` making the content larger than the window, the
  title ellipsizes to nothing before the buttons move.
- Not a cairo plugin bundle. (a) is not built; the `BOINK_LIBDECOR_DIR` and `libdecor/` hooks remain
  for anyone who ships one.

### Desktop: subscriptions, widgets 3

**Subscriptions.** Same shape as `on_resize` and `on_scheme`: a `Sub("window", name, ...)` view
node under a window. After each walk, `widgets3.afterWalk` computes each window's value and queues
a record only when it changed since that node's last one (by node generation and a hash), so an
idle window sends nothing and idle CPU stays 0.
- `on_window_focus(|focused, m| ...)`: SDL's `SDL_WINDOW_INPUT_FOCUS` of the main window and of
  each open child, read in `loop.syncWindowState` (a focus event already wakes a frame). Records:
  `focus window true|false`.
- `on_appearance(|{ scheme, reduced_motion, scale }, m| ...)`: one record for the three; it
  sends on any change, so it includes `on_scheme`'s changes (that stays for apps that want only
  the scheme). `scale` is DVUI's natural scale times the content scale. `reduced_motion` comes
  from `BOINK_REDUCED_MOTION=1` or the driver's `motion reduce|full`: no OS setting is read (SDL
  exposes none; GNOME's `enable-animations` would need GSettings).
- `on_quit(|reason, m| ...)`: `System` (SDL_EVENT_QUIT: a signal, session end) or `LastWindow`
  (the main window closed without `on_close`). The record runs before the exit; the app cannot
  veto it (the exit rules are unchanged; a veto is `on_close`).
- `on_resize` was already there; window move and online/offline are not done: SDL has no
  network state, and Wayland gives no window position.
- Drivers: script `resize W H`, `window_focus true|false [SEL]`, `motion reduce|full`, `quit`,
  `frames N`; window input `window_focus true|false` (overrides SDL; a scripted run starts
  focused so the dispatch log does not depend on the desktop), `motion reduce|full`.

**Motion.** `transition(ms)` (paint capability) eases a node's background, text and border
colors and its opacity between their values, whether a model hole changed them or a state
(hover, pressed) did: ease-out cubic, per node and color slot, in `widgets3.State.anims`. While
one runs, the host asks DVUI for a frame in 16 ms with `dvui.timer` (not `refresh`), so the
real loop draws ~60 fps only while something moves and goes back to 0 frames when it ends (the
window driver checks: `idle 1000` after a transition, 0 frames). On the testing backend the clock
moves 100 ms a frame, so a 200 ms transition is observable half way (`widgets3-lamp-half.styles`).
`animate(motion, ms, props, children)` is a container that enters with a fade or a vertical or
horizontal grow (DVUI's `AnimateWidget`); `dialog` and an expander's body with `transition` enter
the same way. Reduced motion makes every duration 0 (also DVUI's own `reduce_motion`). Not done:
exit animations (a removed node is gone in the same frame).

**Widgets.**
- `tree_view(props, lens, { key, depth, branch }, item)`: a flat, keyed list of rows (one
  `tree_row` per item, like `each`), so culling, keys and splices work as for any list; a row's
  depth and branch say where it is. Expansion is host-owned (by key, kept across rebuilds) unless
  `expanded_of(|m| keys)` gives it; `on_expand(|key, open, m| ...)` reports toggles. Hidden rows
  (under a closed branch) get `Flags.hidden` and are skipped by the cull collection, so a 300-row
  tree draws only what is visible. Selection: `selected_of`, `on_pick`. Not done: keyboard
  navigation inside the tree (Tab reaches it; arrows do not move the selection).
- `color_picker` (`color_of`, `on_color`, `with_alpha`): DVUI's HSV picker, its HSV kept in the
  host so hue survives grey; without `with_alpha` the alpha is forced to 255.
- `range_slider(lo, hi, props)` (`range_of`, `on_range`, `range_step`): two knobs, the nearer one
  takes a press, arrows move the focused one. `toggle_switch(props, label)`: a checkbox
  (`checked_of`, `on_toggle`) drawn as a switch.
- Flow `justify(End | Between | Evenly)`: the host puts the children in lines by their natural
  widths from the frame before (each child's DVUI min size, minus the margin given), and gives
  each line a lead and gaps; a first frame asks for a second. Children move between line boxes
  when lines change, so their DVUI ids (not the host's state) change then.
- Tables: `resizable({})` gives each header a 6 px drag handle; widths are the host's unless
  `column_widths(lens)` puts them in the model (`colresize` record: column and width, min 16 px).
  `col_align([Start, End, Center])` aligns each column's header and cells.
- `image_of(|m| asset, props)`: an image whose asset the model picks (`src` hole).

**Typed props.** New markers `TreeView`, `ColorPicker`, `RangeSlider`; new capabilities
`accepts_tree`, `accepts_color`, `accepts_range`, `accepts_columns` (on `Table`). Negatives in
tests/desktop/typing/: `bad_expand_on_column`, `bad_color_on_slider`, `bad_range_on_slider`,
`bad_slide_on_range`, `bad_resizable_on_column`, `bad_transition_on_split`.

**Tests.** tests/desktop/apps/widgets3.roc with tests/desktop/scripts/widgets3.txt (both opts):
subscriptions, transitions on the virtual clock (styles goldens `widgets3-motion`,
`-lamp-half`, `-lamp-red`, `-lamp-blue`, `-soft-hover`, `-soft-back`), reduced motion, trees
(`widgets3-tree.rects`, the culled big tree walks at most 20 rows), pickers, flows, tables
(`widgets3-flows`, `-pickers`, `-table`, `-table-resized` rects). The window driver's
widgets.txt has a "More" tab pass (focus, tree, range, toggle, animate, column drag, screenshot
`widgets-more.png`, idle 0 frames after the transitions); widgets.dispatch re-baselined (new
lines only: the appearance and focus records and the More tab's records). The window driver
gained `range SEL LO HI`.

### CSS M1: engine core

The host CSS engine of docs/gpu/styling-css.md, milestone M1. Layout stays on today's DVUI
path, and paint goes to DVUI options.

**Files.** `platforms/desktop/host/css/` is renderer-agnostic: it imports nothing from DVUI or
the tree.
- `tokenizer.zig` (CSS Syntax 3)
- `selector.zig` (Selectors 4 subset and nesting `&`, specificity, right-to-left `Matcher(E)`
  over an adapter, with `Deps`)
- `values.zig` (`var()` substitution, `calc`/`min`/`max`/`clamp`, lengths, colours up to
  oklch)
- `properties.zig` (longhands with a support level each, shorthands, logical properties,
  `PV`)
- `media.zig` (media queries with range syntax, `@supports`)
- `sheet.zig` (rules, `@layer` ranks, nested `@media`, `@property`, bucketed rules by
  id/class/tag, error recovery into `sheet:line:col` check lines)
- `cascade.zig` (matching, sorting, custom properties, then font-size, then the rest)
- `fixtures.zig` + `fixtures.txt` (62 cases)

The glue is `platforms/desktop/host/style.zig`:
- the UA sheet
- HTML element aliases
- the tree adapter
- per-window sheets and theme roles as `--boink-<role>` variables (a `theme_token` resolved at
  draw time, so a theme switch needs no restyle)
- the restyle queue
- sharing
- state sampling
- the mapping onto `props.Style`
- diagnostics
- `dump`

**Cascade.** Sort key is level, then layer, then specificity, then sheet, then order, then
declaration. The levels, lowest first:

| Level | Declarations |
|---|---|
| 0 | UA |
| 1 | author |
| 2 | inline |
| 4 | author `!important` (layers reversed) |
| 5 | inline `!important` (element-attached beats sheet, Cascade 5) |
| 6 | UA `!important` |

Typed props and inline CSS are both inline items, ranked by position. A CSS winner carries
that rank, and the mapping is applied per property group at its winner's rank, interleaved with
`props.apply` of the typed items. So `Dvui.pad(4)` then `style("padding: 8px")` gives 8, and
the reverse order gives 4.

**When it runs.** The styler is off until a `css` or `stylesheet` attribute appears (or
`BOINK_CSS_FULL=1`). A node is engaged only when its window has author sheets or it has inline
CSS. Other nodes keep today's typed path, so apps without CSS cost nothing and keep their
goldens.

**Hover and other states.** `:hover`/`:active`/`:focus*`/`:disabled` in the subject compound
are sampled. The paint differences become the `hover:`/`pressed:`/`focused:`/`disabled:`
state props, as `Dvui.styled` makes them. A hover therefore runs no cascade (`expect restyles
0`). `:checked` restyles on the flag change.

**Invalidation** (the table in styling-css.md 4.8):
- class, attribute and `css` changes restyle the node. They go deep only when a sheet uses the
  class outside the subject.
- structure changes restyle the parent (`:empty`) and the end children (first/last child).
  With `+`, `~` or `:nth-*` in a sheet, they restyle all children.
- media restyles a window when a condition's outcome changes.
- a sheet change rebuilds the window.

Restyles run in depth rounds, and a child is requeued only when an inherited value changed.

**Sharing.** Within one pass, nodes with the same key share one `Computed`. The key is: parent
computed, window, prototype, classes, id, flags, selector attributes, and position (positional
sheets only). There is no sharing for inline CSS, or when a sheet uses sibling combinators or
another element's state.

**Memory.** The computed arena is compacted when garbage passes 3× the live styles.

**Measured** (`tests/desktop/scripts/css.txt`, `--opt=speed`, the testing backend; mounting
10,000 rows of `row.item > label`):
- with a `+` rule in the window's sheets (no sharing): 40,022 restyles in 72 to 77 ms, about
  1.9 µs each
- the same window restyled with the `+` sheet removed (sharing): 20,021 restyles, 19,994
  shared, in 11.8 ms
- the 41-node CSS demo mounts in 0.2 ms

Idle CPU in a real window with the engine on (`todos-css` in `desktop-test-window`): 0 frames,
0 ticks over 3 s.

**Tests.**
- `todos-look` (examples/desktop/todos.roc), `todos-css` (tests/desktop/apps/todos_css.roc,
  stylesheet and inline CSS) and `todos-full` (todos.roc with `BOINK_CSS_FULL=1`) give the same
  `todos*.rects`/`.styles` goldens byte for byte. The goldens were written at HEAD before any
  engine change.
- `css` covers the rest: sheets from the model, `class_of`, `:checked +`, hover sampling,
  scheme and width media, diagnostics, and the timing.

**Deviations and limits.**
- `:has()` parses but matches nothing, with a check line (M4).
- Per-side border widths draw as one width.
- `font-weight` other than 400/700 draws regular.
- CSS px font sizes map 1:1 to DVUI sizes.
- Child OS windows use the main window's media.
- When a typed prop and inline CSS set parts of the same group on one node, the CSS group
  applies as a whole at its rank.

### CSS M2: Tailwind

Milestone M2 of docs/gpu/styling-css.md: Tailwind v4 through the general CSS path.
Tailwind's own CLI makes plain CSS, the app compiles it in, and the M1 engine parses and
cascades it like any sheet. Nothing in the host names Tailwind except the unknown-class
check (`tailwindLike`, M1).

**Pipeline.**
- `app.css` next to the app: `@import "tailwindcss" source(none)`, the preset
  `packages/dvui/boink.css`, `@source "./"`, optionally
  `@custom-variant dark (&:where(.dark, .dark *))`.
- `scripts/tailwind.sh -i app.css -o tw.css`: the pinned standalone CLI (v4.3.5, MIT, one
  binary, no Node). It is downloaded on first use into `tools/tailwind/4.3.5/`, for
  linux x64/arm64 (glibc or musl), macOS x64/arm64 or Windows x64, and its SHA-256 is
  checked against the release's `sha256sums.txt`.
- The app: `import "tw.css" as tw : Str` and `Dvui.stylesheet(tw)`. The generated
  `tw.css` is checked in, so `roc build` and every other step need no Tailwind.
- `zig build tailwind` regenerates every `tw.css` in `tailwind_apps` (build.zig), and
  `zig build tailwind-check` fails on a stale one. `roc build` has no pre-build hook:
  SDK users run `scripts/tailwind.sh` (shipped in the SDK with the preset and
  `examples/tailwind/`).
- The dev loop: `tailwindcss --watch` plus `File.follow_text!` (new: the text now and
  after every change) into the model behind `Dvui.stylesheet_of`.
  `examples/desktop/tailwind/todos.roc --live-css=FILE` does this: no restart, and the
  model survives.

**Theme bridge.** `boink.css` is an `@theme` block: `--color-<role>` (and
`--color-on-primary`, `--color-muted`, ...) is `var(--boink-<role>)`, so `bg-primary` reaches a
role through the general `var()` path. It also sets the browser's default 16px on `html`.

**Engine additions** (`css/`; fixtures in `fixtures.txt`, 9 new cases, two on real
Tailwind output checked in under `css/tailwind/`, included with `include FILE`):
- `color-mix()` (CSS Color 5) in srgb, srgb-linear, xyz(-d50/-d65), lab, lch, oklab, oklch,
  hsl and hwb. It handles the hue methods, premultiplied alpha, powerless hues, and
  percentage normalization with an alpha multiplier. The values match Chromium.
  `@supports (color: color-mix(...))` now holds, so Tailwind's oklab branch wins.
- A theme role or `currentcolor` mixed with `transparent` (or with itself): Tailwind's
  `bg-primary/10`. The role stays a draw-time token, written `primary*0.100`, and the walk
  multiplies the alpha. `currentcolor` gets a `current_a` value. Mixing a role with another
  colour is invalid, so it is a check line.
- `lab()`, `lch()`, `color(srgb|srgb-linear|xyz ...)`.
- `calc(infinity)` is clamped to 1e7 (`rounded-full`).
- Logical border styles, `border-inline-start` and the like.
- Vendor-prefixed values are dropped silently (`display: -webkit-box`).
- `-webkit-line-clamp` is known and reported.
- `box-shadow`: visible outer layers of one colour are merged (the widest layer's geometry,
  alphas composed). Tailwind's `shadow-*` is 2 or 3 black layers, and becomes one shadow with
  no check line. The spread is drawn (DVUI's negative `shrink`), so a ring
  (`0 0 0 2px c`) draws. Layers of different colours (a ring next to a shadow) are a check
  line.
- `accent-color` is supported: it fills a checked checkbox, and inherits.

**Mapping changes** (style.zig, walk.zig):
- A CSS `font-size` is an em size. It is drawn at DVUI's cap-height size, times
  `cap_ratio` 0.729 (Vera/DejaVu Sans; other sans faces are within 3%). A CSS `line-height`
  is divided by `line_ratio` 1.164. Text now matches Chromium's by eye. The `css*` goldens
  were re-baselined for this (font sizes and the rects that follow from them). The
  `todos-*` goldens are unchanged.
- `label` matches only `p` and `span`. With `b`, `strong` and `small` it got Tailwind's
  preflight `bolder` and `80%` at once. `separator` no longer matches `hr`, whose preflight
  `height: 0` hid DVUI's line.
- A checkbox, slider, range, toggle, colour picker or progress bar ignores
  `background-color` and `border`, as a native `<input>` does: Tailwind's preflight sets both
  on every `input`.
- `group-hover:`. A sheet with `:hover` in a non-subject compound (`Sheet.other_hover`)
  changes two things:
  - The walk tracks hover on nodes whose class such a selector names.
  - A hover change restyles that node's subtree, or its siblings' subtrees with sibling
    combinators.

  A subject `:hover` alone is still sampled, with no restyle (`css.txt`'s
  `expect restyles 0` holds).
- Check lines are keyed by declaration and message, so a shorthand gives one line, not
  one per longhand.

**Tests.**
- `zig test css/root.zig`: 71 fixtures, plus unit tests for role mixing and infinity.
- `desktop-test-dvui`:
  - `todos-tw` (examples/desktop/tailwind/todos.roc): styles golden, hover and
    `group-hover`.
  - `tailwind` (tests/desktop/tailwind/kitchen.roc): about 150 utilities. It has four
    styles goldens (base, `peer-checked`, hover, dark), and its `checks` line lists exactly
    the 13 check lines of the unsupported utilities.
- `desktop-test-window`: `todos-tw` with screenshots (light, hover, dark, reloaded), idle 0
  frames with a watch running, and hot reload: run.sh appends a rule to the followed
  copy, and the window restyles with no restart. Then `tw-web.mjs` takes the same states
  of `todos.html` in headless Chromium (`.tmp/screens/todos-tw-web-*.png`).

**Sizes.**
- `tw.css` for the todos: 10.1 KB (8.6 KB minified, 2.6 KB gzipped).
- The kitchen sample: 26.9 KB.
- The stripped todos window executable is 12.17 MB, against 12.11 MB for the typed
  `todos` (+61 KB: the sheet, `follow_text!` and the dev-loop code).
- The CLI: 109 MB per developer machine, never shipped.

**What is reported** (a check line when it wins on a node):
- font weights other than 400/700;
- `tracking-*`, `uppercase`;
- transforms, gradients, `backdrop-*`, `animate-*`, `line-clamp-*`;
- dashed borders, per-side borders (`border-b-2`, `divide-y`);
- shadow layers of different colours;
- the layout approximations of M1 (margins, insets, `absolute`) until the Taffy wiring.

**Deviations and limits.**
- Layout still comes from DVUI until the Taffy wiring lands. In the comparison with
  Chromium, the flex column's cross-axis stretch is missing: rows and the input are
  fit-width, not full-width.
- `::placeholder` and `::selection` match nothing (M4).
- `:has()` is a check line (M4).
- A text entry's padding is DVUI's.
- `cap_ratio` is one constant for every face.
- The checked-in `tw.css` must be regenerated after a class change. `tailwind-check` says
  when it is stale.

### CSS M3: Taffy layout

Milestone M3 of docs/gpu/styling-css.md: the Zig port of Taffy (`zig/taffy`, a path
dependency like `zig/tls-records`) lays out a window's tree; DVUI only paints and handles
input at the rects Taffy gives. Opt-in: `Dvui.layout(Css)` on a window, or
`BOINK_LAYOUT=css` for every window without the prop (`Dvui.layout(Dvui)` keeps DVUI's).

**Files.** `host/layout.zig` (no DVUI: the retained layout tree, the style mapping, Taffy's
tree interface, the measure functions; unit tests in `desktop-test-engine`), `host/place.zig`
(the DVUI glue: text measure with DVUI's fonts, the walk hooks), small hooks in
`walk.zig`, `cull.zig`, `widgets.zig` (`o.rect == null` guards), `style.zig` (layout
dirtiness, the M3 check lines), `script.zig` (`expect layouts`, the bench line, the
`css/` goldens).

**The layout tree.** One `LNode` per tree node (a slot array by handle, reset when the
handle's generation changes; unused entries swept every 256 frames): Taffy's cache, the
unrounded and final layouts, the mapped `taffy.Style` (rebuilt when the node is
layout-dirty or its parent's mapping key changed), the children in flow (not display
none, not hidden, not a child OS window, dialog or toasts), the recorded min size of a
measured leaf, and two memos (`measureRoot`'s answer and `layoutRoot`'s box), cleared
with the cache.

**Roles.** Containers (window, column, row, flow, stack, grid, field, button, scroll,
unknown) are Taffy nodes with children. Everything else is a leaf: text (measured exactly:
`Font.textSize`, greedy word wrap for `wrap: Words`, the widest word as min-content; the
height is DVUI's: line heights between lines, the last line's text height) or a DVUI
composite (select, expander, checkbox, image, table, reorder ...: its recorded min size).
A culled list is a leaf too (DVUI lays out its rows; `cull.zig` keeps working unchanged).

**The mapping.** The typed props keep their DVUI meaning: items at the start (a button
centres), `Fill` is `flex: 1 1 auto` on the main axis and `align-self: stretch` on the
cross axis, `equal` is `flex: 1 1 0` with no min size, the typed gap on the main axis
(both axes for a grid or a flow), `cols`/`col_sizes` as `repeat(n, minmax(0, 1fr))` /
`auto` / `%` / px tracks, a stack as a 1x1 grid with the anchors as self alignment. The
computed CSS winners override with their exact values: display, direction, wrap,
grow/shrink/basis, align/justify (items, self, content, `space-around`, baseline),
margins, insets, position, sizes with `calc()` (a px+% handle), min/max, aspect-ratio,
box-sizing, overflow, gaps, grid templates (named lines, `repeat(auto-fill/fit)`),
auto rows/columns/flow, areas and placement (`span`, names, `a / b`). A box the author's
CSS made (`display` from a stylesheet or inline) or a child of one, in a parent that sets
no `align-items`, stretches (CSS's `normal`): Tailwind views lay out as in a browser.

**When layout runs.** `place.beginWalk` scans the tree's dirty paths once per frame:
a layout-dirty node (mount, unmount, a typed layout prop, a restyle whose layout winners
differ — `style.zig` marks it even when the typed style is equal, e.g. a flex-basis only),
a font change below a container, a new scale or theme count (everything) invalidate the
node's style and the caches up to its root. A window resize is a new root box. A measured
leaf whose min size changed (by 0.5 px or more) invalidates and asks for one more frame. A
clean root is two comparisons (no Taffy call): idle frames do no layout work.

**Placement.** Roots: the window, and any container DVUI places (in a composite, a
popover, a dialog, a culled list's rows). `beginRoot` gives DVUI the root's min size
(Taffy's `compute_size`), `layoutRoot` lays it out in the border box DVUI gave it. Each
child of a placed container gets `Options.rect` relative to the parent's content rect,
margin 0, Taffy's padding and border, no expand, gravity or min/max. A measured leaf is
walked in a slot box at its rect (the widget fills it with its own padding and border,
and the box's min size is what is recorded): one extra `BoxWidget` per composite, exact
sizes for widgets whose tag sits on an inner widget. A scroll placed by Taffy has an
unbounded main axis (its overflow axis is `scroll`), its inner box takes the children's
extent as min size, and its scrollbar width is the gutter DVUI drew last frame. Overlays
(dialogs, popovers, menus, toasts) are separate roots in DVUI's floating windows.

**Tests.** `desktop-test-dvui` runs every app script again with `BOINK_LAYOUT=css` (both
opts); their `.rects` goldens are under `tests/desktop/goldens/css/` (the `.styles`
goldens are shared: the layout changes no style). `desktop-test-window` runs `run.sh`
twice, the second time with `BOINK_LAYOUT=css` (`<name>-css.txt` inputs where coordinates
differ: tag rects have no gap margin). `tests/desktop/apps/flexgrid.roc` (a
`Dvui.layout(Css)` window, so both modes) checks flex grow/shrink/basis, wrap, grid
templates/areas/spans, absolute insets, percent sizes, wrapped text, 10,000 culled rows,
no layout while idle (`expect layouts 0`) and a restyle that changes only a flex-basis.

**Cost** (`--opt=speed`, this machine; `layout:` lines of the scripts): todos 19 runs,
144 us per run, 0.28 ms at most in a frame; widgets3 62 runs, 42 us per run; extras 370
runs, 23 us per run, 0.53 ms at most in a frame; flexgrid 5 runs, 102 us per run; the
100k-row culled list 13 us per run, walk + dispatch 57-73 us per frame (DVUI layout
49-63 us); idle frames 0 runs, 0 us. Idle CPU in the window suite is unchanged (0 ticks).

**Not yet (M3).**
- Not the default (since "CSS layout default" it is): typed views lay out differently in places (an `equal` row's
  children fill their slots, a grid's text cells stretch to the column, an explicit
  height wins over `align(Stretch)`, a `range` is its min size, not 4 px tall) and tag
  rects lose DVUI's gap margins (window scripts with coordinates near an edge differ).
- A composite's size comes from DVUI's min size of the last frame: one settle frame
  after it changes (reduced by `endRoot`, "CSS layout default").
- Inline layout (text runs flowing around boxes), `display: contents`/`table`, `order`,
  baseline alignment of composites, and the paint of `overflow: hidden` outside a scroll
  are M4.

### CSS layout default

The user's decision (2026-11-21): the CSS (Taffy) layout of "CSS M3" is the default of every window.

**Switch.** `place.State.default` is `.css`; `BOINK_LAYOUT=dvui` makes DVUI's layout the default of every
window (`BOINK_LAYOUT=css` is the default spelled out); `Dvui.layout(Dvui)` keeps it for one window and is
**deprecated** (kept for one release; then the DVUI layout path and its emulations, the gap margins,
`justifySpacer`, `walkGrid`/`widgets.gridCols` and `widgets3.flowJustify`, are removed).
`style.layout_css` (the M1/M2 "until M3" check lines) defaults to true accordingly.

**Typed props: kept as fixed CSS defaults** (4.9 "Layout"). A typed `row`/`column` is
`align-items: flex-start`; a box whose `display` comes from the author's CSS keeps CSS's `normal`
(stretch). Making typed containers stretch was rejected: every typed view would change (buttons as wide
as their column), and Tailwind views already lay out as in Chromium. docs/desktop/CONCEPTS.md "Layout"
states the rule for app authors.

**The M3 behaviour changes, reviewed.**

| Change | Verdict | Why |
|---|---|---|
| `equal` row: children fill their slots (layout-row `e1..e3` 20/40/20 → 127/126/127) | accepted | `equal` is `flex: 1 1 0`; CSS ignores `width` as the basis then. TROUBLESHOOTING has the wrapper |
| grid text cells stretch to the column (extras-grid) | accepted | typed grids are `justify-items: stretch` (CSS grid's `normal`); `justify(Center/End)` places them |
| explicit height beats `align(Stretch)` (layout-row `f1`, `f3` 40 → 16) | accepted | CSS: stretch applies only to an `auto` cross size |
| `range_slider` 204×4 → 200×24 | **the DVUI path was wrong**, CSS is right | `slider_defaults.override(o)` with a typed width replaces `min_size_content` whole, so DVUI's layout drew the range 4 px tall with no visible knobs (screenshot `widgets-more-dvui.png`). 200×24 equals the slider's natural size (`slider#level` 200×24 in both layouts). Not changed in the deprecated path (its goldens stay as they are) |
| select 51×28 → 39×16, icon 24 → 16 | **not reproduced** | in this tree both layouts give the same sizes: `controls` select 51×28, icons 16×16 and 24×24, image 24×24; `signup` select 87×28; the widgets example's icons 20×20 and its image 24×24 (all four tabs dumped in both layouts). The icon measures 16×16 for the first frame only (DVUI's min size before `height(Px(20))` applies through the aspect ratio), which is probably what was seen |
| tag rects without DVUI's gap margin; drag coordinates near edges | accepted | a rect is the border box, as in CSS; `widgets.txt` uses the CSS coordinates, `widgets-dvui.txt` the old ones |
| button 28 → 27 px, text 16 → 15 at some positions (extras-forms `#toast`), rows 16/17 | **fixed** | leaf measures are now whole pixels: width `ceil(x - 0.05)` (never less than the text needs), height `round(x)` (DVUI's 15.97 px line → 16, 14.4 → 14, 19.2 → 19). Fractional heights made identical widgets 1 px apart after Taffy's rounding |
| plot `width(Px(200))` 212×122 → 200×110 | accepted | typed `Px` sizes are the border box for every widget (DVUI added its padding for some widgets, not for others: the canvas next to it was 200×110 in both) |

**Settle frames.** `place.endRoot`: after a root's children were walked (before its widget reports its
min size to DVUI), when a measured leaf inside recorded a new size during the walk (`Stats.records`), the
root is measured again and the widget's min size raised. A composite holding the root (tabs, expander,
popover, a button's content) then has its settled size at the end of the first frame. The widgets example
settles in 2 frames (was 3; DVUI's layout: 2); in a window, a screenshot right after start-up showed the
status label over the tab content before (`.tmp/screens/layout/widgets-home-css.png`, the old run), and is
right now. The cost: one `measureRoot` per root and frame with a new record (cache hits elsewhere); idle
frames still do no layout. Left: `cull` settles in 4 frames (DVUI's layout 3): DVUI places a culled
list's rows, and their width follows the list leaf one frame later.

**Goldens.** `tests/desktop/goldens/*.rects` are the CSS layout's (moved from `css/`); the DVUI layout's
moved to `goldens/dvui/` and are read under `BOINK_LAYOUT=dvui` (script.zig). `desktop-test-dvui` runs each
script by default and again with `BOINK_LAYOUT=dvui`; the window suite runs `run.sh` twice, the second time
with `BOINK_LAYOUT=dvui` (`<name>-dvui.txt` inputs; `widgets-css.txt` became `widgets.txt`, the old
`widgets.txt` `widgets-dvui.txt`). Every moved golden is byte for byte the reviewed `css/` one except
eight, re-recorded for the whole-pixel measures: `css`, `css-wide` (14.4 px labels 14 everywhere, rows
16, the page 177 → 174), `extras-forms` (`#toast` 27 → 28), `extras-styles` (a 19.6 label 19 → 20),
`layout-text` (`#italic` 20 → 19, the labels below 1 px up), `overlays-dialog` (85.9 → 86),
`widgets3-table` and `widgets3-table-resized` (47.9 → 48). No `dvui/` golden and no `.styles` golden
changed.

**Screenshots** (`.tmp/screens/css-default/`, real windows, X11): `todos-{css,dvui}.png` (identical to
the eye), `widgets-{home,panes,data,more}-{css,dvui}.png` (the range slider with knobs only under CSS;
the plot 12 px smaller; the rest the same), `todos-tw-{light,hover,dark}-{css,dvui}.png` and
`todos-tw-*-desktop-vs-chromium.png` (the input row and the rows full-width as in Chromium; left: the
entry's and checkbox's own sizes, DVUI's padding, M2's known limits).
