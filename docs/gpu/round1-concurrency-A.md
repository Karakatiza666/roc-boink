# Round 1, designer A: concurrency for the GPU desktop platform

Angle: the cleanest functional design that fits Roc and Shpadoinkle's
continuation model. Every type below was checked with the real compiler
(`tools/roc/roc`, nightly-2026-11-18) against stub modules. The stubs and the
three apps are in `.tmp/conc/design/` (gitignored scratch, see 9).

## 0. Verdict in one paragraph

**The view is the nursery.** A task is a direct-style fiber that waits in place
(as `Await` does on the web with JSPI), never holds the model, and changes it
only by writes `s -> s`. It can commit writes at any time, not only at the
end. Every task has an owner: a `live` node of the view (the task runs while
its block is mounted and restarts when its key, a hole, changes), the block of
the handler that spawned it, or a parent task. When the owner goes, the task is
cancelled. Cancellation is Zig `std.Io`'s model mapped onto Roc's `?`: every
wait is a cancellation point that gives `Err(Cancelled)`. A cancelled task's
writes are dropped, so a stale response can never land. Waiting for several
things at once goes through four generic combinators, `all!`, `both!`,
`race!` and `timeout!`. A child never outlives the call that started it.
WebSockets are the roc-websocket pull API (`Ws.Core`) over host-owned
connections. The host runs Roc on one UI thread with hand-rolled fibers on
guarded `mmap` stacks, and runs I/O on a `std.Io` thread.

| Concern | Answer in this design |
|---|---|
| Render and react to UI events | Handlers run on the UI thread between fiber steps; one render per frame |
| Parallel HTTP, wait for all or any | `Fiber.all!`, `both!`, `race!`, `timeout!`, or simply several `live` nodes |
| Permanent websockets updating the model | A `live` task per connection that loops on `receive!` and commits each message |
| Timers | `io.sleep!`; keyed `spawn!` gives debounce and restartable timers |
| Stdio | `io.read_line!` (a wait), `io.print!` (buffered, no wait) |
| Cancellation | Owner-driven and structured; cooperative through `?`, with a watchdog |
| Testability | `Io.scripted` for task logic (runs today in plain Roc), plus a deterministic simulation host with a virtual clock |

## 1. Facts established

### 1.1 Roc side

| Fact | How verified |
|---|---|
| Roc code is single-threaded with non-atomic refcounts. The block host's allocator (`hostlib/alloc.zig`) has global state, no atomics and no locks | Read the source: 0 matches for `Mutex`, `atomic` or `threadlocal` |
| Effectful `=>` calls into the host are plain synchronous C ABI calls. A host that switches stacks inside a hosted function is invisible to the Roc frames above it | `platforms/shpadoinkle/Host.roc` and the JSPI design (docs 5.3) already rely on this |
| **A record field cannot be polymorphic.** `Drv :: { fork! : Box(({} => Box(({} -> a)))) => U64 }` is rejected with "The type variable a is not declared in this scope". So a capability record such as `Ctx` or `Await` cannot carry a generic `all!` | `.tmp/conc/poly.roc` |
| **A hosted function can be generic**, used at several types in one app. `fork_raw! : Box(({} => Box(({} -> a)))) => U64` and `join_raw! : U64 => Box(({} -> a))` in a platform module, with `all! : List(({} => a)) => List(a)` on top, type-check at `U64` and at `Str` in the same app. The host treats the result as an erased callable and frees it with `decrefErasedCallable` (`on_drop`), so it never needs the layout of `a` | `.tmp/conc/pf/` + `app.roc` (`roc check`: no errors) |
| A where-clause interface works too: `all! : io, List((io => a)) => List(a) where [io.fork! : io, (io => a) => Join(a), io.join! : io, Join(a) => a]`, with a `Script` type that runs children in sequence. It builds and prints `2 1` | `.tmp/conc/wh.roc` |
| Effectful self tail recursion is a loop: 10,000,000 levels of a `match step!(...)` recursion run in the default 8 MiB stack (speed build). So a receive loop written as recursion (`pump!` below) is safe | `.tmp/conc/tco.roc` |
| Tasks as values (CPS over one step type) also type-check and run, with a pure interpreter (section 8) | `.tmp/conc/cps.roc` |
| Direct-style task logic runs with no host: `Io.scripted` answers HTTP from a table and makes sleeps return at once. Output: `Ok(["roc-lang", "roc-ray"]) \| Err(HttpErr(NetworkError))` | `.tmp/conc/design/tasktest.roc` |

### 1.2 Zig 0.17 std: what `std.Io` gives and what it does not

| Item | Finding (`tools/zig/lib/std`) |
|---|---|
| Interface | `std.Io` is a vtable interface. `io.async`, `io.concurrent`, `Future.cancel`, `Group` (`async`, `concurrent`, `await`, `cancel`), `Select`, `Batch`, `Queue(T)`, `Mutex`, `Condition`, `Event`, `Timeout.sleep` (`Io.zig:1296`, `:1338`, `:1496`, `:578`, `:2384`) |
| Cancellation | `error.Canceled` from the next cancelation point. A call that can return it is a cancelation point (`Io.zig:1302`). `recancel` and `swapCancelProtection` exist. Section 2 uses the same model |
| Implementations | `Io.Threaded` (a thread pool, blocking syscalls) and `Io.Evented` with fibers: `Uring` on Linux, `Kqueue` on the BSDs, `Dispatch` on macOS (`Io.zig:31`). Fibers only on x86_64, aarch64 and riscv64 (`Io/fiber.zig:1`) |
| Context switch | `std.Io.fiber.contextSwitch` is `pub` and `inline`. It saves sp, fp and pc, and lists every other register as clobbered. A host can reuse it for its own fibers |
| Fiber stacks in `Uring` | `min_stack_size = 60 * 1024 * 1024` for each fiber, allocated through the backing allocator in one `alignedAlloc` (`Io/Uring.zig:256`, `:302`). There is **no guard page**: an overflow writes into the next allocation. Freed fibers go to a per-thread free list |
| Threads in `Uring` | Work-stealing over `thread_limit` threads, by default the CPU count minus one (`InitOptions`, `Io/Uring.zig:791`). A fiber can move between threads. `thread_limit = 0` gives one thread |
| HTTP and TLS | `std.http.Client` (`fetch`, `request`, `connectTcp`) with TLS 1.2 and 1.3 (`crypto/tls/Client.zig:214`), and a CA bundle (`Certificate.Bundle.rescan`). It is written against `std.Io`, so it runs on either implementation |
| WebSocket | Only a server upgrade in `std.http.Server` (`:494`, `:522`). There is no client |

**Conclusion.** `std.Io.Evented` is the right tool for the host's *I/O*, but we
should not run Roc tasks on its fibers:

- No guard page, so a deep Roc recursion would corrupt memory silently.
- A fixed 60 MiB stack for each fiber.
- Work stealing across threads by default. That is unsound with non-atomic
  refcounts and a single-threaded allocator unless `thread_limit = 0`.
- The scheduler does not know about the GUI frame loop.

We hand-roll Roc fibers instead: about 200 lines of Zig on top of
`std.Io.fiber.contextSwitch`, with our own stacks, our own scheduler and our
own cancellation. The I/O itself (sockets, TLS, HTTP, stdin, DNS) runs on one
`std.Io` instance on an I/O thread (section 3).

### 1.3 Why the current shapes exist (history to keep)

- Handlers and replies are continuations `s -> s`. Tasks do not get the model,
  so it stays unique and writes are in place (docs 5.3, "The task gets no
  model").
- One primitive for each kind (`send!`, `say!`, `wait!`), because each
  capability field and each reply type costs code in every zoom instance
  (docs 7.2). On the desktop, size matters less. Even so, the `Io` record below
  keeps five monomorphic fields.
- A reply carries the handle of its *scope* block and finds the env at reply
  time, so a moved item still gets its write. A removed block drops it. Tasks
  keep exactly this.
- Subscriptions are view nodes whose lifetime is the mounted block, including
  `show` and `switch` parts (`freeBlock` writes `UNSUB`). `live` generalises
  this: a subscription that is a whole task.

## 2. The proposal

### 2.1 Where each piece lives

| Layer | New or changed | Why there |
|---|---|---|
| `packages/core` (platform-free) | `Io(s)`: the capability of a running task, five monomorphic fields, methods for waits, `commit!`, `peek!`, keyed `spawn!`. `View.live`, the `Live` node. `Ctx.spawn!` with a key: the existing `Ctx.cancel!(key)` also cancels it, and `debounce!` becomes a 3-line wrapper over a keyed spawn. `Remote(a)` and `resource` (a 15-line library over `live`). `Io.scripted` | The view IR must name the task type (`live`), so `Io(s)` must be in core. Every field is monomorphic (1.1) |
| Platform module `pf.Fiber` | `all!`, `both!`, `race!`, `timeout!` (generic in the result and the error) | They need generic hosted functions (1.1), and only a platform can declare those |
| Platform module `pf.WsDesk` | roc-websocket adapter (section 5) | It calls hosted functions |
| `packages/html` | Re-exports `live` and `resource` | The same nodes on the web (section 7) |

### 2.2 Types (checked; the stubs are `.tmp/conc/design/{Io,Fiber,Live,WsDesk}.roc`)

```roc
## core: the capability of a running task with writes into `s`.
Io(s) :: {
	wait! : U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) },  # every wait (kinds as in Await)
	commit! : (s -> s) => {},           # apply a write now
	model! : {} => s,                   # for peek!: the model of the task's scope
	spawn! : Str, (Io(s) => {}) => {},  # start a child under a key ("" = no key)
	say! : U32, Str => {},              # no-reply calls: print, log, cancel a child
}

# Methods (all are Roc functions over the five fields):
commit!    : Io(s), (s -> s) => {}
peek!      : Io(s), (s -> a) => a
sleep!     : Io(s), U64 => Try({}, [Cancelled])
request!   : Io(s), Io.Request => Try(Io.Response, [Cancelled, HttpErr([Timeout, NetworkError])])
get_text!  : Io(s), Str => Try(Str, [Cancelled, HttpErr([Timeout, NetworkError]), BadUtf8])
now!       : Io(s) => I64
read_line! : Io(s) => Try(Str, [Cancelled, EndOfInput])
print!     : Io(s), Str => {}
spawn!     : Io(s), Str, (Io(s) => Try({}, e)) => {}
cancel!    : Io(s), Str => {}
zoom       : Io(s), (s -> a), ((a -> a) -> (s -> s)) -> Io(a)
scripted   : s, List({ url : Str, status : U16, body : Str }) -> Io(s)

## core: view node and handler calls.
live       : (s -> Str), (Str, Io(s) => Try({}, e)) -> View(s)
spawn!     : Ctx(s), Str, (Io(s) => Try({}, e)) => {}     # Ctx.spawn! with a key
cancel!    : Ctx(s), Str => {}                             # existing; now also cancels the task with this key
Remote(a)  : [Idle, Loading, Ready(a), Failed(Str)]
resource   : (s -> Str), Lens(s, Remote(a)), (Str, Io(s) => Try(a, [Cancelled, ..e])) -> View(s)

## pf.Fiber: structured concurrency (each child on its own fiber).
all!     : Io(s), List((Io(s) => Try(a, [Cancelled, ..e]))) => Try(List(a), [Cancelled, ..e])
both!    : Io(s), (Io(s) => Try(a, [Cancelled, ..e])), (Io(s) => Try(b, [Cancelled, ..e])) => Try((a, b), [Cancelled, ..e])
race!    : Io(s), List((Io(s) => Try(a, [Cancelled, ..e]))) => Try(a, [Cancelled, ..e])
timeout! : Io(s), U64, (Io(s) => Try(a, [Cancelled, TimedOut, ..e])) => Try(a, [Cancelled, TimedOut, ..e])

## pf.Fiber, private hosted functions (generic; checked in .tmp/conc/pf).
fork_raw!  : Box(({} => Box(({} -> a)))) => U64   # start a child; the result as an erased callable
join_raw!  : U64 => Box(({} -> a))                 # wait for that child
first_raw! : List(U64) => U64                      # wait for the first of these to end; its index
cancel_raw!: U64 => {}                             # cancel; returns when the child has ended
```

That makes **five host fields and four generic hosted functions**. Everything
else is Roc code over them. The app-facing vocabulary is: `live`, `spawn!`
(with a key), `commit!`, the waits, and the four combinators.

### 2.3 Semantics

**Ownership tree.** Each fiber has exactly one owner:

| Started by | Owner | Ends when |
|---|---|---|
| `live(key, task)` in a view | that node's block (the mounted part, so `show` and `switch` parts count, as for `every`) | the block is freed, or `key(model)` changes (then a new fiber starts with the new key) |
| `Ctx.spawn!(ctx, key, task)` in a handler | the handler's scope block (as replies are today) | the block is freed, a new spawn with the same non-empty key replaces it, or `Ctx.cancel!(ctx, key)` |
| `io.spawn!(key, child)` in a task | the parent fiber | the parent ends (its children are cancelled and awaited first), or the same key replaces it, or `io.cancel!(key)` |
| `Fiber.all!` and the others | the calling fiber | the call returns: losers and siblings of a failure are cancelled and awaited before it returns |

So no fiber outlives its owner, and every fiber is reachable from a mounted
block. That is the structured-concurrency invariant, with the view as the root
nursery.

**Write target.** `commit!` goes to the scope block of the task's owner. The
host finds the current env at write time, exactly as for replies today, so an
item that moved still gets its writes. `Io.zoom` lifts writes for a part.
Combinator children write through the same `io` as their parent.

**Writes and rendering.**

- A fiber's `commit!` is applied to the model immediately. Only one piece of
  Roc code runs at a time, and the host holds the one model box, so the write
  is in place.
- The refresh (holes, `live` keys) and the render happen once per loop turn,
  so the writes made in one turn coalesce into one frame.
- A fiber's writes between two waits are atomic with respect to UI events: no
  handler runs in between.
- Writes are applied in program order. Fibers interleave only at waits, so
  there are no data races by construction. This is the JavaScript event-loop
  guarantee.

**Reads.** Tasks do not see the model, so it stays unique. `peek!(f)` reads the
scope's current model through `f` and keeps only what `f` gives. A result that
shares a part of the model makes the next write to that part copy it, and the
debug capture check (docs 6.7) already reports a waiting task that holds such a
part. None of the three apps needs `peek!`. It is there for "read the latest
draft" cases.

**Cancellation (cooperative, through `?`).**

1. `cancel(f)` marks `f`. If `f` is waiting, the wait ends at once with status
   "cancelled", and the host cancels the I/O: an HTTP request is aborted
   through `std.Io` cancel, and a WebSocket `receive!` keeps its message in the
   host queue, so nothing is lost.
2. In a cancelled fiber, every wait returns `Err(Cancelled)` at once, and
   `commit!` and `spawn!` do nothing. So `?` unwinds the task through the
   normal Roc return path, and its refcounts are released correctly.
3. Children are cancelled first (bottom-up). The fiber ends when its body
   returns. Resources it owns (WebSocket connections, section 5) close then.
4. Watchdog: a cancelled fiber that waits 64 more times, or runs 100 ms
   without ending, is aborted. Its stack is dropped and what it allocated
   leaks, as with `task_abort` on the web, and the debug host reports "a task
   ignored its cancellation". Dropping the stacks of cancelled fibers silently
   (no cooperation) was rejected: it would leak on every keystroke of a search
   box.

**Errors.** A task is `Io(s) => Try({}, e)` with any `e`. `Err(Cancelled)` is
the normal end of a cancelled task. Any other error is logged with
`Str.inspect` (the core wrapper does this generically, so the host field stays
`Io(s) => {}`). An error the user should see is committed into the model:
`resource` does that with `Failed(Str)`.

**Scheduling fairness.** Scheduling is cooperative. A fiber that computes for a
long time without a wait delays the frame. The debug host reports a step over
16 ms. `io.sleep!(0)` yields.

## 3. Host model (Zig, Linux first)

### 3.1 Threads

| Thread | Runs | Touches Roc memory |
|---|---|---|
| UI thread | Window and input events, the GPU frame, Roc handlers, holes and refresh, **all Roc fibers**, timers (a min-heap) | Yes, the only one |
| I/O thread | One `std.Io` instance: `Evented` (`Uring`, `thread_limit = 0`) on Linux, or `Threaded` as a fallback. It runs DNS, TCP, TLS, `std.http.Client`, WebSocket framing, stdin reads and file I/O | No: it reads and writes host-owned buffers only |

- **UI to I/O:** a single-producer, single-consumer queue of op records (the
  bytes are copied into the host allocator), and a wake (eventfd, or an io_uring
  `MSG_RING`).
- **I/O to UI:** a queue of completions and an eventfd that the UI loop polls
  together with the display fd and the timer deadline.
- On resume, the UI thread copies a payload into a Roc `List(U8)` or `Str`. That
  is one memcpy, as `reply_bytes` does on the web.

### 3.2 The loop (one turn)

```
1. poll(display fd, completion eventfd, timeout = min(next timer, next vsync))
2. drain input events -> run handlers in order (main stack); spawns go to the ready queue
3. drain completions and due timers -> mark their fibers ready (in completion order)
4. run the ready queue: each fiber resumes until its next wait or its end
   (a fiber started in this step runs in this step); budget about 8 ms, the rest waits a turn
5. if a write happened: refresh (holes; re-evaluate `live` keys: cancel the stale
   fibers, start new ones into the ready queue; free blocks: cancel their fibers)
   -> repeat 4-5 until quiet or the budget is spent
6. render a frame if the UI changed
```

Wait kinds go through the one `wait!` field: HTTP, sleep, now, read_line, plus
WebSocket connect, receive and receive-within (section 5). A wait does three
things:

1. It records the op (with the fiber id).
2. It hands the op to the I/O thread, or puts it in the timer heap.
3. It switches to the scheduler.

The completion puts a result record in the fiber's slot and marks the fiber
ready. When the fiber resumes, the wait returns `{ status, body }`.

### 3.3 Fibers

| Item | Choice |
|---|---|
| Switch | `std.Io.fiber.contextSwitch` (x86_64, aarch64, riscv64). Each switch saves 3 words and clobbers the rest. About 10 to 20 ns |
| Stack | `mmap(16 MiB, PROT_NONE, MAP_PRIVATE \| MAP_ANONYMOUS \| MAP_NORESERVE)`, then `mprotect` all but the lowest 256 KiB to read-write. That leaves a 256 KiB guard below the stack. The size is a platform option |
| Memory per fiber | Virtual: 16 MiB, reserved but not committed. Resident: the pages touched, typically 8 to 32 KiB (Roc frames plus the hosted call's frames). 1,000 fibers use about 16 GiB of virtual space, which is fine on 64-bit with `NORESERVE` |
| Pool | Stacks are reused. On release, `madvise(MADV_DONTNEED)` is called above the first 64 KiB, so one deep task does not keep its pages |
| Stack overflow | Two layers. (1) The allocator canary, as on the web (`canary.check()` in `hostlib/alloc.zig`): it compares sp with the current fiber's limit plus a margin at each allocation and aborts the fiber cleanly. (2) The guard: a SIGSEGV handler on `sigaltstack`. If the fault is in a fiber's guard, the handler marks the fiber aborted and switches to the scheduler; the fiber is never resumed. Otherwise it re-raises the signal |
| `crash` and `roc_crashed` in a fiber | Abort that fiber, cancel its children, log the message, and keep the app running. Its allocations leak (as `task_abort` on the web). A crash on the main stack (in a handler) is fatal, as today |
| Unwinding | Roc code has no landing pads and Zig has no exceptions, so no unwinder runs across fiber stacks. Debuggers show each fiber's stack up to its entry frame |
| Stack probes | LLVM emits probes only for functions with the `probe-stack` attribute. Whether this nightly sets it is **not verified**: my 4 KiB-frame test was constant-folded by LLVM. Roc frames are small (large values go through pointers), and the 256 KiB guard makes a skip unlikely. Open item: build a Roc function with a frame over 4 KiB and look for probes (`__rust_probestack` or an inline loop) |
| Deep recursion | 16 MiB for each fiber against 8 MiB for the main thread, and tail calls are loops (1.1). The web's 1 MiB, with its stack copy at each wait (about 80 KB for the 300-level `tasks.roc` task), is gone: a native wait copies nothing |

**Why not one OS thread for each task:** non-atomic refcounts, the
single-threaded allocator, and the one model box. **Why not run Roc on
`std.Io.Evented`'s fibers:** see 1.2.

### 3.4 The hosted side of combinators

`fork_raw!(box)` creates a child fiber of the current one. The child calls the
boxed `{} => Box({} -> a)`, and the host keeps the returned erased callable in
the child's slot. `join_raw!(id)` waits for the child and returns the callable;
Roc unboxes it and calls it to get `a`. `first_raw!(ids)` waits until any of
them ends. `cancel_raw!(id)` cancels the child and waits until it has ended.

If a result is never joined (the owner ended first), the host frees it with
`decrefErasedCallable`. The web build pays about 105 KB for a `Box.unbox` of a
function in Roc code (docs 8). On the desktop, size is not the constraint, and
it happens at one call site.

## 4. Three apps in full Roc

Each app below passes `roc check` against the real shpadoinkle platform and
the real `core` and `html` packages. The new names come from the stubs in 2.2:
`Live.live` and `Live.resource` stand for the core `live` and `resource`,
`Live.spawn!(ctx, ...)` stands for `ctx.spawn!(key, ...)`, and `Live.cancel!`
stands for `ctx.cancel!`. The widgets are HTML elements because the GPU
frontend's widget names are another round's choice. The concurrency code does
not depend on them.

### 4.1 (a) Dashboard: 5 URLs in parallel, each shown as it arrives, plus a combined result

There are two ways to do it, and both are in the app:

- **Declarative.** Each panel item holds `resource(url, ...)`. All five start
  when the list mounts, so they run in parallel with no combinator. The total
  is a hole over the model. A failure shows in its own panel only.
- **Imperative.** "Refresh all" runs one task with `Fiber.all!`. Each child
  commits its panel as it arrives. The parent commits the summary after all of
  them. Each load has its own 5 s `Fiber.timeout!`. If the panel list is
  removed, the task and its 5 requests are cancelled.

```roc
app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	ws: "/home/george/dev/Karakatiza666/roc-websocket/src/main.roc",
}

import html.Html exposing [each, el, on_click_with, text, text_of]
import core.View
import core.Lens
import core.Ctx
import Io
import Fiber
import Live exposing [Remote]

# (a) A dashboard: five panels load at once; each shows when it arrives;
# the total shows when all have arrived.
Stats : { visits : U64 }

Panel : { url : Str, stats : Remote(Stats) }

Model : { panels : List(Panel), summary : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	panels: ["/api/eu", "/api/us", "/api/asia", "/api/africa", "/api/oceania"].map(|url| { url, stats: Idle }),
	summary: "",
}

panels_lens : Lens(Model, List(Panel))
panels_lens = Lens.new(|m| m.panels, |m, f| { ..m, panels: f(m.panels) })

stats_lens : Lens(Panel, Remote(Stats))
stats_lens = Lens.new(|p| p.stats, |p, f| { ..p, stats: f(p.stats) })

# One load, with its own deadline. Any task can call it.
load! : Io(s), Str => Try(Stats, [Cancelled, TimedOut, HttpErr([Timeout, NetworkError]), BadUtf8, BadStats])
load! = |io, url|
	Fiber.timeout!(
		io,
		5000,
		|i| {
			body = i.get_text!(url)?
			visits = U64.from_str(body.trim()) ? |_| BadStats
			Ok({ visits: visits })
		},
	)

# Declarative: each panel holds its own load, keyed by its URL. All five
# start when the list mounts, so they run in parallel with no combinator.
panel_view : View(Panel)
panel_view =
	el(
		"li",
		[],
		[
			Live.resource(|p| p.url, stats_lens, |url, io| load!(io, url)),
			text_of(|p| "${p.url}: ${show_stats(p.stats)}"),
		],
	)

show_stats : Remote(Stats) -> Str
show_stats = |r|
	match r {
		Idle => ""
		Loading => "loading..."
		Ready(s) => s.visits.to_str()
		Failed(why) => "failed (${why})"
	}

# The total is a function of the model, like any hole.
total : List(Panel) -> Str
total = |panels| {
	ready = panels.keep_oks(
		|p| match p.stats {
			Ready(s) => Ok(s.visits)
			_ => Err(NotYet)
		},
	)
	if (ready.len() == panels.len()) "total ${ready.fold(0, |a, b| a + b).to_str()}" else "${ready.len().to_str()} of ${panels.len().to_str()}"
}

# Imperative: one task loads all five at once, writes each panel when its
# load ends, and writes the summary when all have ended.
refresh! : Io(Model), List(Str) => Try({}, _)
refresh! = |io, urls| {
	all = Fiber.all!(
		io,
		urls.map(
			|url|
				|i| {
					got = load!(i, url)
					i.commit!(|m| { ..m, panels: m.panels.map(|p| if (p.url == url) { ..p, stats: remote_of(got) } else p) })
					Ok(got ?? { visits: 0 })
				},
		),
	)?
	sum = all.fold(0, |a, s| a + s.visits)
	io.commit!(|m| { ..m, summary: "refreshed: ${sum.to_str()} visits" })
	Ok({})
}

remote_of : Try(Stats, _) -> Remote(Stats)
remote_of = |got|
	match got {
		Ok(s) => Ready(s)
		Err(e) => Failed(Str.inspect(e))
	}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("ul", [], [each(panels_lens, |p| p.url, panel_view)]),
			text_of(|m| total(m.panels)),
			el(
				"button",
				[
					on_click_with(
						|m, ctx| {
							urls = m.panels.map(|p| p.url)
							Live.spawn!(ctx, "refresh", |io| refresh!(io, urls))
							{ ..m, panels: m.panels.map(|p| { ..p, stats: Loading }) }
						},
					),
				],
				[text("Refresh all")],
			),
			text_of(|m| m.summary),
		],
	)
```

### 4.2 (b) Chat: two permanent websockets, HTTP history, typing timers

- One `live` task for each room in an `each`. It lives while the room is shown.
  Removing a room cancels its task and closes its socket (1001).
- For each connection attempt, `Fiber.both!` runs the connect and the history
  GET at the same time. Then `pump!` loops on `receive!` (tail recursion, so
  it is a loop; 1.1) and commits each message into that room's item.
- Reconnects use an exponential backoff, from 500 ms up to 30 s.
- Remote typing indicators: each user has a keyed child timer of the room
  task (`io.spawn!("typing ${user}", ...)`). A new typing event replaces the
  timer, so "x is typing" ends 3 s after x's last event.
- Local typing state: a keyed spawn from the input handler. It restarts on
  every key and clears `me_typing` 2 s after the last key.
- Sending: a short task spawned from the handler. The connection is a host
  handle stored in the model, and `send!` does not wait.

```roc
app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	ws: "/home/george/dev/Karakatiza666/roc-websocket/src/main.roc",
}

import html.Html exposing [attr, each, el, on_click_with, on_with, prop_of, show, text, text_of]
import core.View
import core.Lens
import core.Ctx
import ws.Ws
import Io
import Fiber
import Live
import WsDesk

# (b) Chat: one websocket for each room, open while the room is shown, with
# reconnects; the history loads over HTTP at the same time as the connect;
# "x is typing" for 3 s after x's last typing event; our own typing state.
Line : { from : Str, text : Str }

Room : {
	id : Str,
	lines : List(Line),
	status : Str,
	link : [Offline, Online(WsDesk.Conn)],
	draft : Str,
	typing : List(Str),
	me_typing : Bool,
}

Model : { rooms : List(Room) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rooms: ["general", "random"].map(new_room) }

new_room : Str -> Room
new_room = |id| { id, lines: [], status: "", link: Offline, draft: "", typing: [], me_typing: Bool.False }

rooms_lens : Lens(Model, List(Room))
rooms_lens = Lens.new(|m| m.rooms, |m, f| { ..m, rooms: f(m.rooms) })

# The wire format: "said\tfrom\ttext" and "typing\tfrom".
Event : [Said(Line), Typing(Str), Other]

parse : Ws.Message -> Event
parse = |msg|
	match msg {
		Text(t) =>
			match t.split_on("\t") {
				["said", from, said] => Said({ from, text: said })
				["typing", from] => Typing(from)
				_ => Other
			}
		Binary(_) => Other
	}

# The task of one room. It lives while the room is shown (`live` below) and
# reconnects with a growing delay. The connect and the history load run at
# the same time.
room_task! : Str, Io(Room) => Try({}, _)
room_task! = |id, io| reconnect!(io, id, 500)

reconnect! : Io(Room), Str, U64 => Try({}, _)
reconnect! = |io, id, delay| {
	io.commit!(|r| { ..r, status: "connecting" })
	next_delay =
		match Fiber.both!(io, |i| connect!(i, id), |i| history!(i, id)) {
			Ok((conn, lines)) => {
				io.commit!(|r| { ..r, status: "online", link: Online(conn), lines })
				ended = pump!(io, conn)
				io.commit!(|r| { ..r, status: "offline: ${Str.inspect(ended)}", link: Offline })
				500
			}
			Err(Cancelled) => return Err(Cancelled)
			Err(err) => {
				io.commit!(|r| { ..r, status: "failed: ${Str.inspect(err)}" })
				(delay * 2).min(30_000)
			}
		}
	io.sleep!(next_delay)?
	reconnect!(io, id, next_delay)
}

connect! = |io, id| {
	opened = (WsDesk.connect(io).connect!)({ url: "wss://chat.example.com/rooms/${id}" })?
	Ok(opened.conn)
}

history! = |io, id| {
	body = io.get_text!("https://chat.example.com/rooms/${id}/history")?
	Ok(
		body.split_on("\n").keep_oks(
			|row|
				match parse(Text(row)) {
					Said(line) => Ok(line)
					_ => Err(NotALine)
				},
		),
	)
}

# Receive until the connection ends. Each message is one write.
pump! : Io(Room), WsDesk.Conn => WsDesk.Error
pump! = |io, conn|
	match (WsDesk.ops(io).receive!)(conn) {
		Ok((next, msg)) => {
			match parse(msg) {
				Said(line) => io.commit!(|r| { ..r, lines: r.lines.append(line), typing: r.typing.drop_if(|u| u == line.from) })
				Typing(user) => {
					io.commit!(|r| if (r.typing.contains(user)) r else { ..r, typing: r.typing.append(user) })
					# One timer for each user: a new typing event starts it again.
					io.spawn!(
						"typing ${user}",
						|i| {
							i.sleep!(3000)?
							i.commit!(|r| { ..r, typing: r.typing.drop_if(|u| u == user) })
							Ok({})
						},
					)
				}
				Other => {}
			}
			pump!(io, next)
		}
		Err(err) => err
	}

# Send from a handler: a short task of this room. `send!` does not wait.
send! : Ctx(Room), Room, Str => {}
send! = |ctx, room, payload|
	match room.link {
		Online(conn) =>
			Live.spawn!(
				ctx,
				"",
				|io| {
					_ = (WsDesk.ops(io).send!)(conn, Text(payload))?
					Ok({})
				},
			)
		Offline => {}
	}

room_view : View(Room)
room_view =
	el(
		"section",
		[],
		[
			Live.live(|r| r.id, room_task!),
			el("h2", [], [text_of(|r| "#${r.id} (${r.status})")]),
			el("ul", [], [text_of(|r| Str.join_with(r.lines.map(|l| "${l.from}: ${l.text}"), "\n"))]),
			show(|r| !r.typing.is_empty(), el("p", [], [text_of(|r| "${Str.join_with(r.typing, ", ")} typing...")])),
			el(
				"input",
				[
					prop_of("value", |r| r.draft),
					on_with(
						"input",
						|s, r, ctx| {
							if !r.me_typing {
								send!(ctx, r, "typing\tme")
							}
							# Our typing state ends 2 s after the last key.
							Live.spawn!(
								ctx,
								"me typing",
								|io| {
									io.sleep!(2000)?
									io.commit!(|x| { ..x, me_typing: Bool.False })
									Ok({})
								},
							)
							{ ..r, draft: s, me_typing: Bool.True }
						},
					),
				],
				[],
			),
			el(
				"button",
				[
					attr("type", "submit"),
					on_click_with(
						|r, ctx| {
							send!(ctx, r, "said\tme\t${r.draft}")
							{ ..r, draft: "", me_typing: Bool.False }
						},
					),
				],
				[text("Send")],
			),
		],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[each(rooms_lens, |r| r.id, room_view)],
	)
```

### 4.3 (c) Search box with debounce and cancellation of the stale request

The debounce is just `sleep!(250)?` at the start of the task. The cancellation
is ownership:

- **Declarative.** The `resource` key is the query. A new query cancels the old
  fiber, whether it is in its sleep (that is the debounce) or in its request
  (that request is aborted).
- **Imperative.** A keyed spawn from the input handler does the same: the next
  key press replaces the task.

In both forms, a cancelled task's `commit!` is dropped, so an old response
can never overwrite a newer one. No request id or sequence number is needed.

```roc
app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	ws: "/home/george/dev/Karakatiza666/roc-websocket/src/main.roc",
}

import html.Html exposing [attr, el, on_click_with, on_input, on_with, prop_of, text, text_of]
import core.View
import core.Lens
import core.Ctx
import Io
import Live exposing [Remote]

# (c) Search as you type: wait 250 ms after the last key, then search. A new
# query cancels the old task, in its sleep (the debounce) or in its request
# (the stale request is aborted, and its write can never land).
Model : { query : Str, hits : Remote(List(Str)), other : Str, other_hits : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { query: "", hits: Idle, other: "", other_hits: [] }

hits_lens : Lens(Model, Remote(List(Str)))
hits_lens = Lens.new(|m| m.hits, |m, f| { ..m, hits: f(m.hits) })

search! : Io(s), Str => Try(List(Str), [Cancelled, HttpErr([Timeout, NetworkError]), BadUtf8])
search! = |io, q|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		body = io.get_text!("https://search.example.com/?q=${q}")?
		Ok(body.split_on("\n"))
	}

show_hits : Remote(List(Str)) -> Str
show_hits = |r|
	match r {
		Idle => ""
		Loading => "searching..."
		Ready(hits) => Str.join_with(hits, "\n")
		Failed(why) => "error: ${why}"
	}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			# Declarative: the search is a function of the query.
			el("input", [prop_of("value", |m| m.query), on_input(|s, m| { ..m, query: s })], []),
			Live.resource(|m| m.query, hits_lens, |q, io| search!(io, q)),
			el("pre", [], [text_of(|m| show_hits(m.hits))]),
			# Imperative: the handler starts the task under a key; the next
			# key press replaces it. "Cancel" drops it.
			el(
				"input",
				[
					attr("id", "other"),
					on_with(
						"input",
						|s, m, ctx| {
							Live.spawn!(
								ctx,
								"search",
								|io| {
									hits = search!(io, s)?
									io.commit!(|x| { ..x, other_hits: hits })
									Ok({})
								},
							)
							{ ..m, other: s }
						},
					),
				],
				[],
			),
			el(
				"button",
				[
					on_click_with(
						|m, ctx| {
							Live.cancel!(ctx, "search")
							m
						},
					),
				],
				[text("Cancel")],
			),
			el("pre", [], [text_of(|m| Str.join_with(m.other_hits, "\n"))]),
		],
	)
```

The task logic runs with no host (`tasktest.roc`, output in 1.1):

```roc
io = Io.scripted({}, [{ url: "https://search.example.com/?q=roc", status: 200, body: "roc-lang\nroc-ray" }])
a = search!(io, "roc")   # Ok(["roc-lang", "roc-ray"])
b = search!(io, "zig")   # Err(HttpErr(NetworkError))
```

## 5. roc-websocket on this platform

**Choice: the host owns the wire; the app pulls.** Zig does the TCP connect,
the TLS (`std.crypto.tls.Client`), the RFC 6455 client handshake and framing
(about 400 lines, written from roc-websocket's `Protocol` and `Frame`), and the
Pong replies. Each connection has a bounded inbound queue of whole messages
and an outbound byte queue.

| `Ws` feature | Provided | How |
|---|---|---|
| `Core` (`send!`, `receive!`, `close!`) | yes | `send!` queues and **does not wait**, so a handler can send through a short spawned task. `receive!` is a wait. `close!` sends Close; `receive!` then delivers the rest and ends with `Closed({ by: Us, .. })` |
| `Connect` | yes | `connect!` is a wait. `Refused(Str)` when the upgrade is refused |
| `ReceiveWithin` | yes | A host deadline. `TimedOut` loses nothing (the message stays queued) |
| `Ping`, `Pong` | yes | Control frames from the host. The host answers Pings even while the Roc fiber is busy |
| `Buffered` | yes | Bytes in the outbound queue: the backpressure signal for sending |
| `Frames`, `Poll` | no | The host assembles messages. `ReceiveWithin` replaces the idle deadline |
| `Accept`, `Topics`, `Persist`, `AutoResponse` | no | A desktop client. A listener with `Accept` could come later |

```roc
WsDesk.Conn :: { id : U64 }            # a host handle; every call returns it unchanged
WsDesk.Errors : [Cancelled, Refused(Str), Network(Str), TooLarge(U64)]
WsDesk.Error : Ws.Error(WsDesk.Errors)
WsDesk.Ops : Ws.Core(WsDesk.Conn, WsDesk.Errors, Ws.ReceiveWithin(WsDesk.Conn, WsDesk.Errors,
	Ws.Ping(WsDesk.Conn, WsDesk.Errors, Ws.Buffered(WsDesk.Conn, WsDesk.Errors, {}))))
WsDesk.ops : Io(s) -> WsDesk.Ops                                   # receive! waits, so the ops come from an Io
WsDesk.connect : Io(s) -> Ws.Connect(WsDesk.Conn, WsDesk.Errors, {})
```

The model is **pull**: a `live` task loops on `receive!` (`pump!` in app b).
The push form needs no adapter work: `Ws.drive!(WsDesk.ops(io), conn, state,
handlers)` runs `Ws.Handlers` over the pull connection in pure Roc, and the
handlers commit through the captured `io`. Generic code (`Ws.messages`,
`Ws.close_and_wait!`) works unchanged.

| Topic | Rule |
|---|---|
| Ownership | A connection belongs to the **task** that opened it: the `live` or spawned task, of which combinator children are a part. The host closes it with 1001 when that task ends. So hiding a room, or removing it from the list, closes its socket |
| Inbound backpressure | When a connection's queue reaches its limit (for example 1,024 messages or 16 MiB), the host stops reading the socket, and TCP flow control pushes back on the server. Pull gives this for free; a push callback could not |
| Burst rendering | Each message is one write, but the frame renders once per turn. For high-rate feeds the adapter can add `WsDesk.drain!(io, conn) : Try((WsDesk.Conn, List(Ws.Message)), WsDesk.Error)`, which takes all queued messages at once, so one write covers them |
| Handle in the model | A handle can be stored in the model (`Online(conn)`), since it is a plain id. A send after the owner ended gives `Closed` |

**Option B, rejected for v1:** the host gives a TCP/TLS byte stream
(`Ws.Bytes` + `Ws.Random`), and the app uses roc-websocket's pure `Client.open!`
(full `Ws.Raw`, `Poll`, `ReceiveWithin`). It needs no Zig WebSocket code, but:

- Pong replies happen only while Roc reads.
- Every read is a fiber wait.
- The connection value carries protocol state, so it must stay in one fiber.
  Sending from the UI would then need a mailbox, which is one more primitive.

This option is still possible later for apps that need `Frames`.

## 6. Testability

| Level | Tool | What it covers |
|---|---|---|
| Task logic | `Io.scripted(model0, script)`: HTTP answers from a table, sleeps return at once, and the `Fiber` combinators run their children in order (`Fiber` asks the `Io` for its mode through `wait!` kind 0, and a scripted `Io` gives no host calls). It runs in a plain effectful Roc program, with no host and no platform: `tasktest.roc` (1.1) | Parsing, error paths, which URLs are fetched, retry decisions |
| View plus tasks | `TestHost`. A `live` node is in the view IR, so TestHost *can* list the tasks a model runs: each node with its current key. That is unlike `ctx.spawn!` today, where a task cannot come back out of the Ctx. A test checks which tasks run for a model (`TestHost.live_keys`), and runs one with `Io.scripted` to check its result. Pure Roc cannot collect the commits of a running task (an effectful callback has no state to append to), so commit sequences are tested in the simulation host below | Which tasks a view starts; keys after a write; task results |
| Races and timing | A **deterministic simulation host**: the desktop host built headless, with a virtual clock and the I/O thread replaced by a script (HTTP responses and WebSocket messages at virtual times). The real fibers and the real scheduler run on one thread, so a run is reproducible. A driver sends input, advances the clock (`advance 250ms`) and checks the model or the frame. Every step and every run is bounded (brief: no endless loops) | Debounce, stale-request cancellation, reconnect backoff, typing timers, watchdog, owner cancellation, backpressure |
| Release smoke | Real sockets against `platforms/.../serve.mjs`-style local servers | TLS, framing, real timers |

The simulation host is the main reason to keep **all** scheduling in our own
Zig scheduler rather than inside `std.Io.Evented`. With our scheduler, virtual
time is a different timer source and a script queue.

## 7. Same API on the web block platform

- The JSPI tasks already suspend in place.
- Cooperative cancellation fits JSPI exactly: a suspended wasm stack cannot be
  destroyed, only resumed. The runtime resolves the pending promise with
  "cancelled", and the task unwinds through `?`.
- `live` needs a template op like `SUB` (mount and unmount), plus a key hole
  that the refresh compares.
- `commit!` is a new import (apply a write now and mark the refresh). The
  `Fiber` hosted functions become `runTask` children in `runtime.js`.
- `Await` and `Ctx.spawn!(Await => (s -> s))` stay as thin wrappers:
  `spawn_await = |task| |io| io.commit!(task(Await.new(io.wait!)))`.
- The existing apps keep compiling. The wasm size of `live` and `Io` is paid
  only by apps that use them (an open measurement).

## 8. Rejected alternatives

**Tasks as values (CPS or a free monad interpreted by the host).** This
checked and ran (`.tmp/conc/cps.roc`):

```roc
Step(s) := [Done(s -> s), Get(Str, (Try(Str, [Net]) -> Step(s))), Sleep(U64, ({} -> Step(s)))]
Task(a, s) := { run : (a -> Step(s)) -> Step(s) }.{ ok, then, get, sleep, write }

search : Str -> Step(Model)
search = |q|
	Task.sleep(250)
		.then(|{}| Task.get("/?q=${q}"))
		.then(|r| Task.ok(|m| { ..m, hits: r ?? "error" }))
		.write()
```

Pros:

- No fibers, so it runs anywhere, including wasm without JSPI.
- Pure, so `expect` can test it.
- Generic combinators are pure Roc, so `all` needs no generic host.
- A task value can be inspected.

Cons, which decide it:

- Roc has no backpassing or do-notation any more, so every wait is a nested
  closure.
- `?`, `var`, `for` and `while` stop at each `.then`: the chat app's reconnect
  loop and the error early returns turn into hand-written recursion over
  continuations.
- Every step allocates a closure, and the host must interpret a recursive
  nominal type (compiler issue roc#12237 territory).
- Shpadoinkle already chose direct style on the web.

Kept as the design for a fiber-less target, if one is ever needed.

**Other rejected options:**

| Alternative | Why not |
|---|---|
| Roc tasks on `std.Io.Evented` fibers | No guard page, 60 MiB fixed stacks, work stealing by default, a scheduler outside the frame loop (1.2) |
| An OS thread for each task | Non-atomic refcounts, a single-threaded allocator, one model box |
| `io.all!(...)` as a method on the core capability | A record field cannot be polymorphic (1.1). The cost is writing `Fiber.all!(io, ...)` instead of `io.all!(...)` |
| A where-clause `io` type in every task signature | It works (1.1), but it puts constraints on every app annotation. Kept as an option for libraries that want to be generic over the platform |
| Promises or futures exposed to apps (`fork!` and `join!` handles) | Handles that escape break the "no child outlives its call" rule and add one more concept. The four combinators cover the use cases. `fork_raw!` and `join_raw!` stay private |
| Channels or mailboxes as a primitive | The model is already the shared state, and `live` keys are already the signal from UI to task. With host-handle WebSockets, a UI send is a short spawn. A channel can be added later over keyed spawn plus a model queue |
| Actors | A `live` task with a socket already is one: its mailbox is its socket plus the model. A separate actor API would duplicate `live` |
| Algebraic-effect handlers | Roc has none. Emulating them needs the CPS form above |
| Tasks that get the model `s` | The model would be shared while the task holds it, so every write would copy it (docs 5.3). Only `peek!(f)`, explicit and narrow |
| Writes only at the end of a task (today's `Await`) | It cannot show progress (each panel as it arrives) or stream messages. It stays as a wrapper |
| Killing a cancelled fiber at once | It leaks the fiber's live values on every cancel (each keystroke in a search). It is kept only as the watchdog's last resort |
| Elm-style subscriptions with a `Msg` | Shpadoinkle has no `Msg`. `live` gives the same lifetime rule with continuations |
| FRP streams and stream combinators | More API for less: a loop in a `live` task is the stream, and holes already derive values |

## 9. Risks and open items

| Item | Note |
|---|---|
| Stack probes in Roc's LLVM output | Not verified (3.3). Mitigation: a 256 KiB guard plus the allocator canary |
| SIGSEGV recovery on a guard hit | Switching away from a signal handler is not async-signal-safe in general. It is safe here only because the faulting fiber is never resumed and the UI thread was running exactly that fiber. If in doubt, make a guard hit fatal and rely on the canary for the graceful path |
| Cooperative scheduling | A long pure computation in a fiber blocks frames. The debug host reports steps over 16 ms. `sleep!(0)` yields |
| `peek!` on a zoomed `Io` in an `each` item | The getter needs the env at read time, as replies do. It could be root-only in v1 |
| Generic hosted functions | Checked with `roc check` only, not run on a host yet. The ABI is a pointer for every `a`, so one Zig symbol serves all instantiations. Confirm with glue generation |
| `Io` record in each zoom | Five closures per zoom instance (as `Ctx` has three). Measure the size on the web build |
| Log noise for `Cancelled` | `finish!` in the stub logs every error. The host knows that the fiber was cancelled and drops that line |

## 10. Files

- `/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/conc/design/`
  - `Io.roc`, `Fiber.roc`, `Live.roc`, `WsDesk.roc`: the stubs. `Fiber` runs
    its children in order.
  - `dashboard.roc`, `chat.roc`, `search.roc`: section 4. Each passes
    `roc check` against the real shpadoinkle platform and the core and html
    packages.
  - `tasktest.roc`: built and run.
- `/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/conc/`
  - `pf/` and `app.roc`: generic hosted fork and join.
  - `poly.roc`: a polymorphic field is rejected.
  - `wh.roc`: the where-clause form.
  - `tco.roc`: tail calls are loops.
  - `cps.roc`: the rejected CPS form.

These files are gitignored scratch. Copy them to `experiments/` if the next
round wants to keep them.
