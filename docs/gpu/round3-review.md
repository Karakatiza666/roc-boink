# Round 3: adversarial review of the concurrency API (round2-concurrency.md)

Status: review, 2026-11-19. Reviewed: `docs/gpu/round2-concurrency.md` and its stubs (`.tmp/conc2/`).
Method: four new apps written against the round-2 stubs from the app author's seat, then rewritten
against a proposed revision. Every app, before and after, type-checks with the project compiler
(`tools/roc/roc check`, nightly-2026-11-18-a520eed, each run under `systemd-run ... MemoryMax=16G`).
The round-2 apps (`dashboard`, `chat`, `search`, `stdio`) also still check against the revised
stubs, unchanged. The new `when!` was also built and run on `Io.scripted`.

| Where | What |
|---|---|
| `.tmp/conc3/` | Round-2 stubs, plus the existing frontend vocabulary the stub lacked: `Ui.each`, `Ui.each_with`, `Ui.focus`, `Ui.show`, `Ui.field` (input + blur), `Ctx.focus`. No concurrency change. `check.sh` runs the capped check |
| `.tmp/conc3/apps/` | The four apps on the round-2 API: `ticker.roc`, `uploads.roc`, `form.roc`, `lines.roc`; `uploads_rows.roc` (the row style of 3.3 on the round-2 API); `probe_types.roc` (type probes) |
| `.tmp/conc3p/` | The same stubs with the proposed changes (section 4) |
| `.tmp/conc3p/apps/` | The four apps on the proposed API; `ticker_generic.roc` (the exchange component made generic); `r2_*.roc` (the round-2 apps, unchanged, still check) |
| `.tmp/conc3p/core/whentest.roc` | `when!` on `Io.scripted`, run: prints `Ok(3) \| Err(Canceled)` |

## 0. Verdict

The core of round 2 is right and I would keep it: direct-style fibers, `write!` of `s -> s` applied
at once, writes dropped after cancel, ownership by view nodes, `task_of` keys as "cancellation by
data", host-owned WebSockets. The type system did **not** fight: closed error unions of different
children unify in `Task.all!`, and one `?` mixes WebSocket and HTTP errors (`probe_types.roc`, P1 and P2).

What fights the author is one missing primitive and two scope rules:

1. **A task cannot wait for the model.** Every app that coordinates through the model (a queue
   scheduler, a submit that waits for checks, a socket that follows a symbol list) polls with
   `sleep!(50..100)` or pushes the work into handlers, where it is duplicated and racy. One
   primitive, `io.when!(s -> Try(a, _))`, removes the polling, the duplication, the need for
   channels, and the reason to keep socket handles in the model.
2. **`io.run!`/`io.latest!` children die when the starting task returns, and their keys are
   invisible to `ctx.cancel!`.** The doc says the two vocabularies "have the same meaning"; they
   do not, and the difference produces silent stale writes (3.3).
3. **Cleanup writes are impossible.** "Writes dropped after cancel" also drops the write that says
   "I am no longer running", so badges, statuses and slot counters go stale on every cancel.

The strongest pattern I found needs no new API at all: **status-driven row tasks** (`show` +
`task`/`task_of` inside `each`). Queues, retries, cancel-all, removal and per-field validation
become plain model writes; the tasks follow by data. Round 2 does not mention it. It should be the
first entry of the patterns table.

## 1. Findings, ranked by severity

| # | Severity | Finding | Fix (section 4) |
|---|---|---|---|
| F1 | High | No way to wait for a model change: polling or logic in handlers | `Io.when!` (D1) |
| F2 | High | `io.run!`/`io.latest!` children are canceled when the starting task's body returns; their keys live in a scope that `ctx.cancel!`/`ctx.latest!` cannot see, so a blur and a submit start two checks of one field and the stale one lands | Owner-scoped `run!`/`latest!`/`cancel!` (D2) |
| F3 | High | Writes dropped after cancel include cleanup writes: a stored `Online(conn)`, a "live" badge, a `Running` status, a slot counter stay stale forever | `Io.defer!` (D3); do not store handles (D6) |
| F4 | High (docs) | The status-driven row-task pattern is missing; authors reach for one global scheduler with ids, guards and reconciliation (`uploads.roc`: 107 lines, 3 bug guards) | Patterns table (D4) |
| F5 | Medium | `await!` of a child that returns `Try` gives a nested `Try`: `(f.await!()?)?`, and `Task.all!` has to unwrap twice | Flat `await!` (D5) |
| F6 | Medium | A WebSocket closes when its *task* ends, not its scope: a reconnect loop that leaves a session without an error keeps the old socket open until the task ends | Connection owned by the current scope (D6) |
| F7 | Medium | Spec holes: a task canceled by its own write; `read!` in an `each` item whose block is freed; crash of a root with model state "running"; `print!` after cancel | Rules (D7) |
| F8 | Medium | Sliding-window concurrency (stdin to HTTP, in order) has a silent footgun: forget the drain and the scope end cancels the last N requests unprinted | Recipe shape (D8) plus D5; no new primitive |
| F9 | Low | Tool mode cannot exit when its input is done | `Io.exit!` (D9) |
| F10 | Low | A component with a shared part writes `{ ..p, local: { ..p.local, x } }` everywhere | `Lens.local` (D10) |
| F11 | Low (platform) | No upload progress: progress per item needs chunked requests | Later: progress writes on `Request` (D11) |
| F12 | Info | Snapshot-plus-stream merges reorder in any API (the snapshot lands after newer live updates) | App rule: fill only where absent (3.1) |

Not proposed, after trying: `Task.pool!`/`for_each!(limit)`, channels, `ctx.once!` (exhaust-map),
a retry helper, `all_limit!` (section 5).

## 2. Evidence

### F1: no wait on the model

Three of the four apps needed it. `uploads.roc` (round 2): the scheduler polls and reconciles.

```roc
## Polling, because a task cannot wait for the model to change.
scheduler! = |io| {
	var $running = [] # (id, attempt) of the tasks this scheduler started
	while Bool.True {
		items = io.read!(|m| m.items)
		for (id, attempt) in $running {
			still = items.any(|it| it.id == id and it.attempt == attempt and it.status == Running)
			if !still {
				io.cancel!("up ${id}")
			}
		}
		...
		io.sleep!(100)?
	}
}
```

Consequences: up to 100 ms of latency on every start and every cancel; a wake 10 times a second
forever (the host's "0 % idle CPU" goal is gone while this window is open); and in the 100 ms after
"Cancel all", the old upload can still write `Done` over `Canceled` unless every write is guarded:

```roc
set_if_run = |m, id, attempt, f| set(m, id, |it| if it.status == Running and it.attempt == attempt f(it) else it)
```

`form.roc` (round 2): submit waits for the checks in flight by polling every 50 ms.

`ticker.roc` (round 2): adding a symbol has to happen in the handler, because the socket task cannot
notice that the list changed. So the subscribe logic exists twice (on connect in the task, on add in
the handler), the handler needs the socket handles (so they are in the model, F3), and the
snapshot of an added symbol is a handler-owned task that is tied to no connection:

```roc
add! = |m, ctx| {
	...
	live = m.exchanges.keep_oks(|e| match e.link { Online(conn) if e.on => Ok((e.host, conn)) _ => Err(Off) })
	for (_, conn) in live {
		_ = conn.send!(Text("sub ${sym}"))
	}
	ctx.run!(|io| { _ = Task.all!(io, live.map(|(host, _)| |c| { ... snapshot!(c, host, [sym]) ... }))? ... })
```

The correctness of that version also rests on an invisible ordering rule: the task must write
`Online(conn)` in the same atomic stretch as its `read!` of the symbols. Write `Online` after the
snapshot (the natural place, "connected once loaded") and a symbol added while the snapshot loads is
never subscribed: the handler sees `Offline`, the task has already read the list.

What others expect: MobX `when(pred)`, Solid `createEffect`/`on`, Kotlin `StateFlow.first { pred }`,
Elm has no tasks but its subscriptions are a function of the model (the same "follow the data" idea).

### F2: the two `run!`/`latest!` vocabularies are not the same

Round 2, 4.1: `io.run!`/`io.latest!` are owned by "the current scope of the running task", which
"ends (the task body returns ...)". So:

```roc
ctx.run!(|io| {
	io.run!(save_draft!)     # canceled at once:
	io.run!(log_event!)      # the body returns on the next line
	Ok({})
})
```

and keys are per scope: `ctx.cancel!("check email")` in a handler cannot reach the task that
`io.latest!("check email", ...)` started inside a submit task. `form.roc` (round 2) has the bug,
which a JavaScript author writes on day one:

```roc
submit! = |io| {
	todo = io.read!(|m| m.fields.keep_if(|f| f.check == Unchecked))
	for f in todo {
		# This key lives in the scope of this task, not in the handler block: a blur
		# of the same field starts a second check that does not cancel this one,
		# and typing (`ctx.cancel!`) does not cancel it either.
		io.latest!("check ${f.name}", |c| { v = verdict!(c, f.name, f.value)? ... })
	}
```

Sequence: submit starts a check of `email = "a@b"`; the user types `"a@bc"` (the input handler's
`ctx.cancel!("check email")` misses it); the old check writes `Valid`; submit reads all `Valid` and
posts a value no server check ever saw. JS has no structure (a promise keeps running); Kotlin's
`launch` in a `coroutineScope` keeps running until the scope's *children* end (the scope waits);
round 2 cancels them. Neither prepares the author for "dies when the parent body returns".

### F3: cleanup writes are dropped

`chat.roc` (round 2) and `ticker.roc` (round 2) store `Online(conn)` and reset it after the session:

```roc
ended = pump!(io, conn)
# Dropped when canceled (the row was turned off): `link` stays
# `Online(conn)` of a closed socket.
io.write!(|p| { ..p, local: { ..p.local, link: Offline, status: "reconnecting" } })
```

In the ticker, turning an exchange off hides its `task` node, so the task is canceled and this write
is dropped (rule 6). The model keeps `Online(conn)` of a closed socket and `status: "live"`; the
header "live: 3/3" stays wrong, and the handlers keep sending on the dead handle (each send an
ignored `Err(Closed)`). The same happens to a `Running` status after a crash, and to any slot counter
kept in a shared part (a natural design for a row-level limit): one cancel leaks a slot, and after
three the queue stops for good. Kotlin answers with `finally` plus `NonCancellable`; Go with `defer`;
round 2 rejected shielding, which is broader than needed (D3 allows writes only).

### F4: the row style

`uploads_rows.roc` is the upload queue with each row owning its upload, on the **round-2 API**:

```roc
row = Ui.row([
	Ui.text_of(line),
	Ui.button("Retry", |it, _ctx| match it.status { Failed(_) | Canceled => { ..it, status: Queued, sent: 0 } _ => it }),
	Ui.show(|it| it.status == Running, Ui.task("upload", upload!)),
])
```

The task's `Io` is the row, so writes need no id; "Cancel all" is one write and every row task ends
in the same loop turn (rule 5); removing a row frees its block; retry is a write. The guards,
attempt counters and reconciliation of `uploads.roc` disappear. Only the slot promotion still polls
(F1). The same shape is the form's per-field check (`show(Checking, task_of(value, check!))`).

### F5: nested `Try` from `await!`

`probe_types.roc` P3 and `lines.roc` (round 2):

```roc
text = (oldest.await!()?)?          # outer: Canceled; inner: the child's own Try
print_oldest! : Io(Model), List(Task.Fut(Try(Str, [Canceled]))) => Try(List(Task.Fut(Try(Str, [Canceled]))), [Canceled])
```

`Task.all!` in the stub does the same (`got = p.fut.await!()?` then `v = got?`). Every child in all
four rounds returns a `Try` with `Canceled` in it (any wait adds it), so the outer layer is noise.

### F6: socket lifetime is the task, not the scope

Round 2, 3.4: "A connection belongs to the task that opened it, and closes (1001) when that task
ends". A reconnect loop is one long task. A session that ends without an error from the socket (an
app decides to resubscribe by reconnecting, a protocol "go away" message, `break` on a parse error)
leaves the old connection open, still Ping-ing and filling its inbound queue up to 16 MiB, until the
task ends. Scoping the connection like `spawn!` children makes one `Task.scope!` per connection the
whole lifetime story (`ticker.roc` after).

### F7: spec holes

| Case | Round 2 says | Hole |
|---|---|---|
| A task's write changes its own `task_of` key or hides its own `show` (the row style does this on every `Done`/`Failed`) | Rule 5: re-check after each write "before the next fiber resumes"; rule 6: a canceled task's writes are dropped | Is the writer canceled at its own write (later writes in the same stretch dropped) or at its next wait? Both are defensible; it must be stated |
| `read!` in an `each` item task after the item is removed | Rule 6: "`read!` still works" after cancel | There is no item to read. The engine's zoom indexes by env; a user lens by key (as the stub's `by_key`) can only crash |
| `Io.focus(io, lens_to_item_i)` written by hand | Allowed | Index lenses retarget to the next item after a removal: a write to the wrong row. Only `each` gives a stable item `Io` |
| Crash in `sync!` (a child of the ticker's `feed!`) | The tree up to the root is abandoned | The row's socket is gone for good, the model still says "live", nothing restarts while the node stays mounted |
| `print!` after cancel | Not listed in rule 6 | A stale task can print a stale result in tool mode |
| `when!` (proposed) whose write does not change its own condition | — | A loop that never waits; see D7 |

### F8: the sliding window

`lines.roc` (round 2), in order with at most 8 requests in flight, is Rust's `buffered(8)` over a
list of futures, and it is good on the round-2 API. The trap is the end:

```roc
	# Drain. Forgetting this loop is silent: the body returns, its scope ends,
	# and the last 8 requests are canceled unprinted.
	while !$flight.is_empty() {
		$flight = print_oldest!(io, $flight)?
	}
```

The proposed version folds the drain into the loop condition (`while $more or !$flight.is_empty()`),
so there is no second loop to forget. With D5 the body loses its nested `Try`.

### F12: ordering of a snapshot and a stream

Not an API bug, but every author of (a) meets it: after `sub X`, live updates and the REST snapshot
race. The host queue keeps updates in order *on the socket*, but once the pump runs beside the
snapshot load (it must, or the queue fills), a snapshot older than a live update can land after it.
The proposed ticker clears the quotes of a connection on open and fills from the snapshot only
symbols with no live value yet (`fill`). Worth a line in the WebSocket docs.

### Things that held up

| Check | Result |
|---|---|
| Error unions in `Task.all!` | Two annotated children, `[Canceled, HttpErr(..), Status(U16), BadUtf8]` and `[Canceled, Parse]`, unify (P1) |
| `?` across WebSocket and HTTP errors in one task | Checks (P2) |
| Swallowing `Canceled` by accident (`Err(_) => ...`) | Harmless: the next wait gives `Canceled` again and the write is dropped. The `Err(Canceled) => return Err(Canceled)` arms in the apps are optional; the docs could say so |
| A reusable component that owns a websocket, lifted into a parent | Works: the ticker's exchange row is one `Ui(Part)` used through `each_with`; `ticker_generic.roc` makes it generic over the parent's shared record (`{ symbols : List(Str), ..r }`). One trap: a generic view value hits the value restriction and must be `row : {} -> Ui(Part(r))` |
| Interleaving of `write!`/`read!` with handlers | Sound: code between waits is atomic, so read-then-write without a wait is a compare-and-set. The ticker relies on it |
| Item moved in a keyed list | The engine's env-based zoom keeps writes on the moved item (round 2, 4.2.1); the row style depends on it |
| Cancel during a write | Cannot happen: a write is not a wait. Only the self-cancel case of F7 needs a rule |

## 3. The four apps: friction per app

### 3.1 (a) Ticker

| Round 2 | Proposed |
|---|---|
| Subscribe logic twice: on connect (task) and on add (handler) | Once: `sync!` diffs wanted and subscribed, on connect and on every change |
| Handles in the model, an `on` guard in `add!`, stale `Online(conn)` and "live" after off (F3) | No handle in the model; `defer!` resets the badge however the scope ends |
| Snapshot of an added symbol: a handler-owned task by host name, not tied to the connection | The snapshot runs in the connection's scope and dies with it |
| Correct only because `Online` is written in the same atomic stretch as the `read!` | No ordering rule to know |
| Snapshot can overwrite a newer live price (F12) | `fill` only where absent |

What a JS or Kotlin author would write: a socket class with `subscribe(sym)` methods called from the
UI, i.e. the round-2 version. The proposed version is the Elm/Solid answer: the UI edits the wanted
list, the socket follows it. Channels are not needed: the model is the mailbox, and `when!` is the
receive (a list in the model is an ordered queue when events, not just state, must be delivered;
`when!` itself is level-triggered, D7).

### 3.2 (b) Upload queue

| Round 2 (one scheduler, `uploads.roc`) | Row style on round 2 (`uploads_rows.roc`) | Proposed |
|---|---|---|
| Ids in every write, `attempt` counters, `set_if_run` guards | No ids, no guards | Same |
| Reconcile the running set every 100 ms | Promote every 100 ms | `when!`: promote when a slot frees, 0 wakes when idle |
| Cancel-all takes up to 100 ms to stop uploads | Same loop turn | Same |
| Retry needs `attempt` to tell the old run from the new | Retry is a write | Same |
| Crash in one upload kills the scheduler and every upload; all stay `Running` | Crash kills one row; it stays `Running` and holds a slot forever | `defer!` turns it into `Failed("stopped")`, the slot frees |

Bounded concurrency did not need a pool primitive: the limit is a pure function of the model
(`count_if(Running) < 3`). A `Task.pool!` would have to solve removal, retry and cancel-all by
itself, which the row style gets from ownership.

### 3.3 (c) Form

| Round 2 (keys in handlers, `form.roc`) | Proposed (row style, `form.roc` after) |
|---|---|
| `ctx.latest!("check ${name}")` per field, `ctx.cancel!` on input | `show(Checking, task_of(value, check!))` per field: a new value cancels by data |
| Submit's checks use `io.latest!` keys the handlers cannot see (F2): a stale `Valid` lands and an unchecked value is posted | Submit writes `Checking` for unchecked fields; the row tasks run them |
| Submit polls every 50 ms | `io.when!(|m| if any Checking Err(Pending) else Ok(m.fields))` |
| Reset of `submit` on every exit path, and none on cancel | One `defer!` |
| Double submit guard: a model flag in the handler (atomic) | Same: no `ctx.once!` needed |

### 3.4 (d) Tool mode

| Round 2 (`lines.roc`) | Proposed |
|---|---|
| Sliding window works; a separate drain loop that is silent when forgotten (F8) | One loop with the drain in its condition |
| `(oldest.await!()?)?` and a 100-character `Fut` annotation | `oldest.await!()?` |
| The window stays open after the last line | `io.exit!(0)` |

A Kotlin author would write `flow.map { async { fetch(it) } }.buffer(8).map { it.await() }`; a
JS author `p-limit` plus `Promise.all` (which loses streaming order). The window over `Fut`s is as
short as either.

## 4. Proposed changes (API diffs)

All are type-checked in `.tmp/conc3p/` (`core/Io.roc`, `core/Lens.roc`, `platform/Task.roc`,
`platform/Host.roc`, `platform/main.roc`).

### D1. `Io.when!` (new; fixes F1)

```roc
## Wait until `f` of the model is `Ok`, and give its value. Returns at once
## when it already is; else `f` runs again after each write (the same pass
## that re-checks `task_of` keys). For a task that follows the model
## without being restarted: a socket that syncs its subscriptions, a
## scheduler that fills free slots, a submit that waits for checks.
when! : Io(s), (s -> Try(a, e)) => Try(a, [Canceled])
```

Pure Roc over one new `call!` kind (13: "park until the next write to this block's model", status 2
when canceled), so no new `Io` field and no generic hosted function. The host keeps parked `when!`
tasks in a list per block and makes them runnable after any write that the rule-5 pass sees, in the
order they parked. `Io.scripted` answers kind 13 with `Canceled` (no writes happen in a script).
Uses: `slots!`, `submit!`, `sync!`. Built and run on `Io.scripted` (`whentest.roc`).

### D2. `io.run!`, `io.latest!`, `io.cancel!` belong to the owner (semantics; fixes F2)

No signature change. A task started with `io.run!`/`io.latest!` is a *sibling* of the starting task,
owned by the same owner as the root of its tree (the view node's block and, for `task_of`, the
current key; the handler's block), in **one key table with `ctx.latest!`/`ctx.cancel!`** of that
block. It outlives the task that started it, not the owner. `Task.spawn!` keeps the round-2 rule
(child of the current scope, canceled when the scope ends): that is the structured tool, used for
helpers like the chat heartbeat and the ticker's `sync!`. Round 2's claim "the same meaning on `Ctx`
and on `Io`" becomes true. Table 4.1 changes in one row:

| Started by | Owner | Ends when |
|---|---|---|
| `io.run!` / `io.latest!(key)` | the owner of the starting task's root (block, and `task_of` key) | the owner ends; `latest!`/`cancel!` with the key from a task **or a handler** of that block |
| `Task.spawn!` | the current scope of the running task | that scope ends; awaited children are kept by awaiting |

### D3. `Io.defer!` (new; fixes F3)

```roc
## Apply `f` when the current scope ends, however it ends: it returns,
## it is canceled, or a task in it crashes. Dropped only when the block is
## gone. For the state that says "this is running" (a status, a slot, a
## badge), so a cancel never leaves it stale. Defers apply last first.
defer! : Io(s), (s -> s) => {}
```

Implementation: `Io`'s `write!` field gains a mode (0 now, 1 at scope end), so `Io` keeps four
fields; `Host.write! : U32, U32, Box(..) => {}`. The host stores the boxed write with the scope and
applies it when the scope closes, is canceled, or is abandoned after a crash (the write is a pure
Roc function run on the main stack, so it is safe after the fiber is gone, unless the fault was in
the allocator, which is fatal anyway). This is shielding for writes only: no I/O after cancel.

```diff
-	write! : (s -> s) => {},
+	write! : U32, (s -> s) => {},        # mode: 0 now, 1 at the end of the current scope
```

### D4. Patterns table: the row style first (docs; fixes F4)

| Pattern | How |
|---|---|
| Per-item work (queue, uploads, per-field checks) | A task inside the `each` item, under `show(status == Running, task(..))` or `task_of(|item| item.value, ..)`. The item's status is the program: cancel, retry and remove are writes |
| Bounded concurrency | A `when!` loop that promotes `Queued` to `Running` while `count_if(Running) < n` (5 lines) |
| A long-lived task that follows the model | `when!` in a loop, diffing against a local `var` |
| Ordered fan-out over a stream | A sliding window of `Fut`s (3.4) |

### D5. Flat `await!`; drop `Fut.cancel!` (fixes F5)

```diff
-spawn! : Io(s), (Io(s) => a) => Task.Fut(a)
-await! : Task.Fut(a) => Try(a, [Canceled])
-cancel! : Task.Fut(a) => {}
+spawn! : Io(s), (Io(s) => Try(a, [Canceled, ..e])) => Task.Fut(Try(a, [Canceled, ..e]))
+await! : Task.Fut(Try(a, [Canceled, ..e])) => Try(a, [Canceled, ..e])
```

`all!` and `race!` lose a line each. `Fut.cancel!` is used by none of the nine apps (round 2's four,
this round's four, plus the row variant); a scope end cancels what was not awaited. The round-2
chat still checks (its heartbeat returns `Try({}, [Canceled])`).

### D6. WebSocket: owned by the current scope; prefer not storing handles (fixes F6, half of F3)

Doc diff for `WebSocket` (3.4): "A connection belongs to the **current scope of the task** that
opened it, and closes (1001) when that scope ends." Recommended shape: one `Task.scope!` per
connection, holding its `spawn!` helpers and its `defer!`. Keep `send!` from handlers (it is
useful for fire-and-forget), but the docs should present it as the second choice: a handle in the
model goes stale when its owner is canceled (F3), while a socket task that sends what the model asks
for (`when!`) cannot.

### D7. Rules to add (fixes F7)

1. A write that makes its own task stale (its `task_of` key changes, its `show` hides, its item is
   removed) cancels it **at that write**: the task's later writes are dropped, it runs on to its
   next wait, which gives `Canceled`. (So `io.write!(Done)` as the last statement is always safe.)
2. `read!` in a task whose block is gone gives the part as it was when the block was freed (the host
   keeps that box until the task ends). No crash; writes are dropped anyway.
3. Hand-written `Io.focus` to a list element is discouraged in the docs; `each` is the stable item `Io`.
4. `when!` that returns at once counts toward the turn's 8 ms budget and yields after it, as
   `yield!` does, so a loop whose write does not change its own condition degrades to one turn per
   frame instead of freezing the UI; the debug host names it. `when!` is level-triggered: it sees
   the model after each write, not every intermediate value.
5. Defers (D3) run on crash. Whether a crashed `task` node restarts is decided after the first real
   app; the proposal keeps round 2's "no restart" and makes the stale state visible instead.
6. `print!`/`eprint!` after cancel are dropped, like writes (a stale result never reaches stdout).

### D8. Sliding window as a documented recipe (F8)

No primitive: `lines.roc` after is the recipe (spawn while the window has room, print the oldest
when full or at the end, one loop).

### D9. `Io.exit!` (new, low; F9)

```roc
## Flush standard output and error, cancel every task, quit with `code`.
exit! : Io(s), U8 => {}
```

One `call!` kind (15). Round 2 lists "a windowless CLI mode" as open; this is the minimal part of it.

### D10. `Lens.local` (new, low; F10)

```roc
## A lens to the `local` part of a `Shared` part: `io.focus(Lens.local({}))`
## writes a component's own state without `{ ..p, local: { ..p.local, .. } }`.
local : {} -> Lens(Lens.Shared(a, b), a)
```

### D11. Upload progress (platform, later; F11)

Not stubbed. Shape: an optional `progress` on the request, a pure function the host applies as a
write while the task is parked (`progress ?: U64, U64 -> (s -> s)`), which makes `Request` generic in
`s`. Chunked uploads cover the apps until then.

## 5. Considered and not proposed

| Idea | Why not |
|---|---|
| `Task.pool!(n)` / `for_each!(limit)` / `all_limit!` | The upload queue's limit is `count_if(Running) < 3` over the model with the row style, and that version also gets removal, retry and cancel-all from ownership, which a pool would need its own API for. The stream case is a 10-line window. Add `all_limit!` only when a static fan-out app needs it |
| Channels / mailboxes | With `when!`, the model is the channel: the ticker's subscription changes and the form's submit both go through it. An ordered event queue is a list in the model drained by a `when!` loop |
| `ctx.once!` (ignore while running, RxJS `exhaustMap`) | A model flag checked in the handler is atomic and one line; with `defer!` its reset is safe |
| Scope end waits for children (Kotlin `coroutineScope`) instead of canceling | With `Try` errors, an early `?` return before `beat.cancel!()` would hang the scope on a heartbeat forever. Round 2's cancel-at-scope-end is right for `spawn!`; D2 fixes the fire-and-forget case instead |
| Restart a crashed `task` node with backoff | Hides crash loops; revisit after real apps (D7.5) |
| `task_of` with `""` meaning "no task" | `show(pred, task(..))` already says it |

## 6. The apps

The code below is copied from the checked files.

### 6.1 (a) Ticker

<details><summary>Round 2: <code>.tmp/conc3/apps/ticker.roc</code></summary>

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui
import pf.Task
import pf.WebSocket

# (a) Ticker, round-2 API. Three exchanges, one websocket each, reconnect with
# backoff; on each (re)connect: subscribe the current symbols, then a REST
# snapshot; then live "SYM\tPRICE" updates. One table, sorted by symbol, with a
# column per exchange. The user adds and removes symbols (sent as "sub X" /
# "unsub X" on the live sockets) and turns an exchange on or off.
Link : [Offline, Online(WebSocket.Conn)]

Exchange : { name : Str, host : Str, on : Bool, link : Link, status : Str, quotes : List((Str, Str)) }

Syms : { symbols : List(Str) }

Model : { exchanges : List(Exchange), shared : Syms, draft : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	exchanges: [
		exchange("binance", "stream.binance.example"),
		exchange("kraken", "ws.kraken.example"),
		exchange("coinbase", "feed.coinbase.example"),
	],
	shared: { symbols: ["BTC", "ETH"] },
	draft: "",
}

exchange : Str, Str -> Exchange
exchange = |name, host| { name, host, on: Bool.True, link: Offline, status: "connecting", quotes: [] }

# The part of one exchange row: its own state and the shared symbol list.
Part : Lens.Shared(Exchange, Syms)

upsert : List((Str, Str)), Str, Str -> List((Str, Str))
upsert = |quotes, sym, price|
	if quotes.any(|(s, _)| s == sym) {
		quotes.map(|(s, p)| if s == sym (s, price) else (s, p))
	} else {
		quotes.append((sym, price))
	}

parse_quote : Str -> Try((Str, Str), [Bad])
parse_quote = |line|
	match line.split_first("\t") {
		Ok({ before, after }) => Ok((before, after))
		Err(_) => Err(Bad)
	}

## Apply quotes, but only for symbols still wanted (BUG BAIT: a snapshot that
## was requested for a symbol removed while it loaded would re-add the row).
apply : Part, List((Str, Str)) -> Part
apply = |p, got| {
	wanted = got.keep_if(|(s, _)| p.shared.symbols.contains(s))
	{ ..p, local: { ..p.local, quotes: wanted.fold(p.local.quotes, |q, (s, v)| upsert(q, s, v)) } }
}

## The snapshot of `symbols` on one exchange.
snapshot! : Io(a), Str, List(Str) => Try(List((Str, Str)), [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
snapshot! = |io, host, symbols| {
	body = Http.get("https://${host}/snapshot?s=${Str.join_with(symbols, ",")}").send!(io, Http.as_text)?
	Ok(body.split_on("\n").keep_oks(parse_quote))
}

## The life of one exchange row: connect, subscribe, snapshot, stream;
## reconnect after 0.5 s doubling to 30 s.
feed! : Io(Part) => Try({}, [Canceled])
feed! = |io| {
	host = io.read!(|p| p.local.host)
	var $backoff = 500.U64
	while Bool.True {
		match WebSocket.connect!(io, { url: "wss://${host}/ws" }) {
			Ok(opened) => {
				$backoff = 500
				conn = opened.conn
				# Atomic until the next wait: no handler can add a symbol between
				# the read and the sends, so nothing is missed or sent twice.
				symbols = io.read!(|p| p.shared.symbols)
				for s in symbols {
					_ = conn.send!(Text("sub ${s}"))
				}
				io.write!(|p| { ..p, local: { ..p.local, link: Online(conn), status: "snapshot" } })
				# Updates queue in the host while the snapshot loads.
				match snapshot!(io, host, symbols) {
					Ok(got) => io.write!(|p| apply(p, got))
					Err(Canceled) => return Err(Canceled)
					Err(e) => io.write!(|p| { ..p, local: { ..p.local, status: "no snapshot: ${Str.inspect(e)}" } })
				}
				io.write!(|p| { ..p, local: { ..p.local, status: "live" } })
				ended = pump!(io, conn)
				# Dropped when canceled (the row was turned off): `link` stays
				# `Online(conn)` of a closed socket.
				io.write!(|p| { ..p, local: { ..p.local, link: Offline, status: "reconnecting" } })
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

pump! : Io(Part), WebSocket.Conn => WebSocket.Error
pump! = |io, conn| {
	while Bool.True {
		match conn.receive!() {
			Ok((_, Text(line))) =>
				match parse_quote(line) {
					Ok(q) => io.write!(|p| apply(p, [q]))
					Err(_) => {}
				}
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

## Add a symbol: subscribe on every live socket now, and load its snapshot
## from those exchanges (the offline ones subscribe on their next connect).
add! : Model, Ctx(Model) => Model
add! = |m, ctx| {
	sym = m.draft.trim().with_ascii_uppercased()
	if sym == "" or m.shared.symbols.contains(sym) {
		m
	} else {
		live = m.exchanges.keep_oks(
			|e|
				match e.link {
					Online(conn) if e.on => Ok((e.host, conn))
					_ => Err(Off)
				},
		)
		for (_, conn) in live {
			_ = conn.send!(Text("sub ${sym}"))
		}
		# One task: three snapshots at once. Owned by the root block, not by
		# the connections: it survives a reconnect, and writes by host name.
		ctx.run!(
			|io| {
				_ = Task.all!(
					io,
					live.map(
						|(host, _)|
							|c| {
								got = snapshot!(c, host, [sym]) ?? []
								c.write!(|x| { ..x, exchanges: x.exchanges.map(|e| if e.host == host { ..e, quotes: if x.shared.symbols.contains(sym) got.fold(e.quotes, |q, (s, v)| upsert(q, s, v)) else e.quotes } else e) })
								Ok({})
							},
					),
				)?
				Ok({})
			},
		)
		{ ..m, draft: "", shared: { symbols: m.shared.symbols.append(sym) } }
	}
}

## Remove a symbol: unsubscribe on every live socket, drop its quotes.
remove! : Model, Str, Ctx(Model) => Model
remove! = |m, sym, _ctx| {
	for e in m.exchanges {
		match e.link {
			Online(conn) => {
				_ = conn.send!(Text("unsub ${sym}"))
				{}
			}
			Offline => {}
		}
	}
	{ ..m, shared: { symbols: m.shared.symbols.drop_if(|s| s == sym) }, exchanges: m.exchanges.map(|e| { ..e, quotes: e.quotes.drop_if(|(s, _)| s == sym) }) }
}

## Str has no ordering in this nightly: compare the bytes.
by_bytes : Str, Str -> [Before, Same, After]
by_bytes = |a, b| {
	(x, y) = (a.to_utf8(), b.to_utf8())
	var $i = 0
	while $i < x.len() and $i < y.len() {
		cx = x.get($i) ?? 0
		cy = y.get($i) ?? 0
		if cx != cy {
			return if cx < cy Before else After
		}
		$i = $i + 1
	}
	if x.len() < y.len() Before else if x.len() > y.len() After else Same
}

## The merged table: one line per symbol, sorted, a column per exchange.
table : Model -> List(Str)
table = |m|
	m.shared.symbols
	.sort_with(by_bytes)
	.map(
		|sym| {
			cols = m.exchanges.map(
				|e|
					match e.quotes.find_first(|(s, _)| s == sym) {
						Ok((_, price)) => "${e.name} ${price}"
						Err(_) => "${e.name} -"
					},
			)
			"${sym}  ${Str.join_with(cols, "  ")}"
		},
	)

row : Ui(Part)
row =
	Ui.row(
		[
			Ui.text_of(|p| "${p.local.name}: ${if p.local.on p.local.status else "off"}"),
			Ui.button("on/off", |p, _ctx| { ..p, local: { ..p.local, on: !p.local.on } }),
			# The socket runs while the exchange is on.
			Ui.show(|p| p.local.on, Ui.task("feed", feed!)),
		],
	)

exchanges_lens : Lens(Model, List(Exchange))
exchanges_lens = Lens.new(|m| m.exchanges, |m, f| { ..m, exchanges: f(m.exchanges) })

view : Ui(Model)
view =
	Ui.col(
		[
			# Stale after "off": the task's last write was dropped.
			Ui.text_of(|m| "live: ${m.exchanges.count_if(|e| e.status == "live").to_str()}/3"),
			Ui.each_with(exchanges_lens, |e| e.name, Lens.shared({}), row),
			Ui.row([Ui.input(|m| m.draft, |m, s, _ctx| { ..m, draft: s }), Ui.button("Add", add!)]),
			Ui.lines(table),
			Ui.input(|_| "", |m, sym, ctx| remove!(m, sym.trim().with_ascii_uppercased(), ctx)),
		],
	)
```
</details>

Proposed: `.tmp/conc3p/apps/ticker.roc`

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui
import pf.Task
import pf.WebSocket

# (a) Ticker, proposed API. Handlers only edit the model (the wanted symbols,
# on/off). Each exchange row owns its socket; inside one connection a `sync!`
# child follows the wanted symbols with `when!` and sends the difference, so
# connect and add/remove are one code path and no handle is kept in the model.
Exchange : { name : Str, host : Str, on : Bool, status : Str, quotes : List((Str, Str)) }

Syms : { symbols : List(Str) }

Model : { exchanges : List(Exchange), shared : Syms, draft : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	exchanges: [
		exchange("binance", "stream.binance.example"),
		exchange("kraken", "ws.kraken.example"),
		exchange("coinbase", "feed.coinbase.example"),
	],
	shared: { symbols: ["BTC", "ETH"] },
	draft: "",
}

exchange : Str, Str -> Exchange
exchange = |name, host| { name, host, on: Bool.True, status: "off", quotes: [] }

Part : Lens.Shared(Exchange, Syms)

parse_quote : Str -> Try((Str, Str), [Bad])
parse_quote = |line|
	match line.split_first("\t") {
		Ok({ before, after }) => Ok((before, after))
		Err(_) => Err(Bad)
	}

## A live update: always wins.
put : Exchange, (Str, Str) -> Exchange
put = |e, (sym, price)| {
	others = e.quotes.drop_if(|(s, _)| s == sym)
	{ ..e, quotes: others.append((sym, price)) }
}

## A snapshot value: only where no live update came first (the pump runs
## while the snapshot loads), and only for symbols still wanted.
fill : Part, List((Str, Str)) -> Part
fill = |p, got| {
	fresh = got.keep_if(|(s, _)| p.shared.symbols.contains(s) and !p.local.quotes.any(|(q, _)| q == s))
	{ ..p, local: fresh.fold(p.local, put) }
}

snapshot! : Io(a), Str, List(Str) => Try(List((Str, Str)), [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
snapshot! = |io, host, symbols| {
	body = Http.get("https://${host}/snapshot?s=${Str.join_with(symbols, ",")}").send!(io, Http.as_text)?
	Ok(body.split_on("\n").keep_oks(parse_quote))
}

## Reconnect loop. One scope per connection: the socket, `sync!` and the
## status badge end with it (the badge by `defer!`, also when the row is
## turned off and the task is canceled).
feed! : Io(Part) => Try({}, [Canceled])
feed! = |io| {
	me = io.focus(Lens.local({}))
	host = io.read!(|p| p.local.host)
	var $backoff = 500.U64
	while Bool.True {
		ended = Task.scope!(
			io,
			|s| {
				s.defer!(|p| { ..p, local: { ..p.local, status: "reconnecting" } })
				match WebSocket.connect!(s, { url: "wss://${host}/ws" }) {
					Ok(opened) => {
						me.write!(|e| { ..e, status: "live", quotes: [] })
						_sync = Task.spawn!(s, |c| sync!(c, host, opened.conn))
						Ended(pump!(me, opened.conn))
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

## Follow the wanted symbols for the life of one connection: subscribe what
## was added, unsubscribe what was removed, fill the added ones from a
## snapshot. The first round (nothing subscribed yet) is the connect.
sync! : Io(Part), Str, WebSocket.Conn => Try({}, [Canceled])
sync! = |io, host, conn| {
	var $subscribed = []
	while Bool.True {
		have = $subscribed
		wanted = io.when!(|p| if p.shared.symbols == have Err(Same) else Ok(p.shared.symbols))?
		added = wanted.drop_if(|s| have.contains(s))
		for s in have.drop_if(|s| wanted.contains(s)) {
			_ = conn.send!(Text("unsub ${s}"))
		}
		for s in added {
			_ = conn.send!(Text("sub ${s}"))
		}
		$subscribed = wanted
		if !added.is_empty() {
			got = snapshot!(io, host, added) ?? []
			io.write!(|p| fill(p, got))
		}
	}
}

pump! : Io(Exchange), WebSocket.Conn => WebSocket.Error
pump! = |io, conn| {
	while Bool.True {
		match conn.receive!() {
			Ok((_, Text(line))) =>
				match parse_quote(line) {
					Ok(q) => io.write!(|e| put(e, q))
					Err(_) => {}
				}
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

add! : Model, Ctx(Model) => Model
add! = |m, _ctx| {
	sym = m.draft.trim().with_ascii_uppercased()
	if sym == "" or m.shared.symbols.contains(sym) {
		m
	} else {
		{ ..m, draft: "", shared: { symbols: m.shared.symbols.append(sym) } }
	}
}

remove! : Model, Str, Ctx(Model) => Model
remove! = |m, sym, _ctx| { ..m, shared: { symbols: m.shared.symbols.drop_if(|s| s == sym) }, exchanges: m.exchanges.map(|e| { ..e, quotes: e.quotes.drop_if(|(s, _)| s == sym) }) }

by_bytes : Str, Str -> [Before, Same, After]
by_bytes = |a, b| {
	(x, y) = (a.to_utf8(), b.to_utf8())
	var $i = 0
	while $i < x.len() and $i < y.len() {
		cx = x.get($i) ?? 0
		cy = y.get($i) ?? 0
		if cx != cy {
			return if cx < cy Before else After
		}
		$i = $i + 1
	}
	if x.len() < y.len() Before else if x.len() > y.len() After else Same
}

table : Model -> List(Str)
table = |m|
	m.shared.symbols
	.sort_with(by_bytes)
	.map(
		|sym| {
			cols = m.exchanges.map(
				|e|
					match e.quotes.find_first(|(s, _)| s == sym) {
						Ok((_, price)) => "${e.name} ${price}"
						Err(_) => "${e.name} -"
					},
			)
			"${sym}  ${Str.join_with(cols, "  ")}"
		},
	)

row : Ui(Part)
row =
	Ui.row(
		[
			Ui.text_of(|p| "${p.local.name}: ${p.local.status}"),
			Ui.button("on/off", |p, _ctx| { ..p, local: { ..p.local, on: !p.local.on } }),
			Ui.show(|p| p.local.on, Ui.task("feed", feed!)),
		],
	)

exchanges_lens : Lens(Model, List(Exchange))
exchanges_lens = Lens.new(|m| m.exchanges, |m, f| { ..m, exchanges: f(m.exchanges) })

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.text_of(|m| "live: ${m.exchanges.count_if(|e| e.status == "live").to_str()}/3"),
			Ui.each_with(exchanges_lens, |e| e.name, Lens.shared({}), row),
			Ui.row([Ui.input(|m| m.draft, |m, s, _ctx| { ..m, draft: s }), Ui.button("Add", add!)]),
			Ui.lines(table),
			Ui.input(|_| "", |m, sym, ctx| remove!(m, sym.trim().with_ascii_uppercased(), ctx)),
		],
	)
```

### 6.2 (b) Upload queue

<details><summary>Round 2: <code>.tmp/conc3/apps/uploads.roc</code></summary>

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui

# (b) Upload queue, round-2 API. Items upload in 256 KiB parts (the platform
# has no upload progress, so progress is per part), at most 3 at once, in the
# order they were added. A failed item can be retried, an item can be removed,
# "Cancel all" stops everything. One scheduler task owns all uploads, because
# a handler in a row cannot see the other rows (to count the slots) and a
# handler at the root cannot cancel a task a row handler started.
Status : [Queued, Running, Done, Failed(Str), Canceled]

Item : { id : Str, name : Str, size : U64, sent : U64, status : Status, attempt : U64 }

Model : { items : List(Item), next : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { items: [], next: 0 }

limit : U64
limit = 3

part : U64
part = 262_144

set : Model, Str, (Item -> Item) -> Model
set = |m, id, f| { ..m, items: m.items.map(|it| if it.id == id f(it) else it) }

## A write that lands only while the item is still the run that started it:
## "Cancel all", a remove or a retry may have changed it while the part was in
## flight, and this task is not canceled at once (see `scheduler!`).
set_if_run : Model, Str, U64, (Item -> Item) -> Model
set_if_run = |m, id, attempt, f| set(m, id, |it| if it.status == Running and it.attempt == attempt f(it) else it)

upload! : Io(Model), Item => Try({}, [Canceled])
upload! = |io, item| {
	parts = (item.size + part - 1) // part
	var $i = 0.U64
	while $i < parts {
		res = Http.put("https://up.example.com/${item.id}?part=${$i.to_str()}").body(Codec.bytes("application/octet-stream"), List.repeat(0, part)).send!(io, Http.response)
		match res {
			Ok(r) if r.status < 300 => {
				sent = ($i + 1) * part
				io.write!(|m| set_if_run(m, item.id, item.attempt, |it| { ..it, sent: sent.min(it.size) }))
				$i = $i + 1
			}
			Err(Canceled) => return Err(Canceled)
			Ok(r) => {
				io.write!(|m| set_if_run(m, item.id, item.attempt, |it| { ..it, status: Failed("HTTP ${r.status.to_str()}") }))
				return Ok({})
			}
			Err(e) => {
				io.write!(|m| set_if_run(m, item.id, item.attempt, |it| { ..it, status: Failed(Str.inspect(e)) }))
				return Ok({})
			}
		}
	}
	io.write!(|m| set_if_run(m, item.id, item.attempt, |it| { ..it, status: Done }))
	Ok({})
}

## Poll every 100 ms: start queued items while fewer than 3 run; cancel the
## task of every item that is no longer `Running` (removed, canceled, retried).
## Polling, because a task cannot wait for the model to change.
scheduler! : Io(Model) => Try({}, [Canceled])
scheduler! = |io| {
	var $running = [] # (id, attempt) of the tasks this scheduler started
	while Bool.True {
		items = io.read!(|m| m.items)
		# Reconcile: cancel the tasks whose item is no longer that run.
		for (id, attempt) in $running {
			still = items.any(|it| it.id == id and it.attempt == attempt and it.status == Running)
			if !still {
				io.cancel!("up ${id}")
			}
		}
		$running = $running.keep_if(|(id, attempt)| items.any(|it| it.id == id and it.attempt == attempt and it.status == Running))
		# Fill the free slots, oldest first.
		free = limit - $running.len().min(limit)
		for it in items.keep_if(|it| it.status == Queued).take_first(free) {
			io.write!(|m| set(m, it.id, |x| { ..x, status: Running }))
			$running = $running.append((it.id, it.attempt))
			io.latest!("up ${it.id}", |c| upload!(c, it))
		}
		io.sleep!(100)?
	}
}

add! : Model, Ctx(Model) => Model
add! = |m, _ctx| {
	id = "f${m.next.to_str()}"
	{ ..m, next: m.next + 1, items: m.items.append({ id, name: "file ${m.next.to_str()}", size: 1_000_000, sent: 0, status: Queued, attempt: 0 }) }
}

cancel_all! : Model, Ctx(Model) => Model
cancel_all! = |m, _ctx| { ..m, items: m.items.map(|it| if it.status == Queued or it.status == Running { ..it, status: Canceled } else it) }

line : Item -> Str
line = |it| {
	pct = if it.size == 0 100 else it.sent * 100 // it.size
	"${it.name} ${pct.to_str()}% ${Str.inspect(it.status)}"
}

row : Ui(Item)
row =
	Ui.row(
		[
			Ui.text_of(line),
			Ui.button(
				"Retry",
				|it, _ctx|
					match it.status {
						Failed(_) | Canceled => { ..it, status: Queued, sent: 0, attempt: it.attempt + 1 }
						_ => it
					},
			),
		],
	)

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("scheduler", scheduler!),
			Ui.row([Ui.button("Add file", add!), Ui.button("Cancel all", cancel_all!)]),
			Ui.each(items_lens, |it| it.id, row),
		],
	)
```
</details>

Proposed: `.tmp/conc3p/apps/uploads.roc` (the round-2 row variant `uploads_rows.roc` differs only in
`slots!`, which polls, and has no `defer!`)

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui

# (b) Upload queue, proposed API. The status is the program: a row uploads
# while its status is `Running` (a task inside `show` inside `each`), and a
# 5-line `slots!` task promotes `Queued` to `Running` while fewer than 3 run.
# Cancel all, retry and remove are plain writes; the row tasks follow them
# at once. No keys, no ids in writes, no polling, no guards.
Status : [Queued, Running, Done, Failed(Str), Canceled]

Item : { id : Str, name : Str, size : U64, sent : U64, status : Status }

Model : { items : List(Item), next : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { items: [], next: 0 }

part : U64
part = 262_144

## Fill the free slots, oldest first, as long as the model allows it.
slots! : Io(Model) => Try({}, [Canceled])
slots! = |io| {
	while Bool.True {
		io.when!(|m| if m.items.count_if(|it| it.status == Running) < 3 and m.items.any(|it| it.status == Queued) Ok({}) else Err(Full))?
		io.write!(|m| { ..m, items: start_first(m.items) })
	}
}

start_first : List(Item) -> List(Item)
start_first = |items|
	match items.find_first_index(|it| it.status == Queued) {
		Ok(i) => items.update(i, |it| { ..it, status: Running }) ?? items
		Err(_) => items
	}

## One row's upload. Its `Io` is the row: writes need no id, a removed row's
## task is gone with it, and a status change (cancel, the task's own
## `Failed`) ends it. The defer frees the slot even if this task crashes.
upload! : Io(Item) => Try({}, [Canceled])
upload! = |io| {
	io.defer!(|it| if it.status == Running { ..it, status: Failed("stopped") } else it)
	item = io.read!(|it| it)
	parts = (item.size + part - 1) // part
	var $i = 0.U64
	while $i < parts {
		res = Http.put("https://up.example.com/${item.id}?part=${$i.to_str()}").body(Codec.bytes("application/octet-stream"), List.repeat(0, part)).send!(io, Http.response)
		match res {
			Ok(r) if r.status < 300 => {
				sent = (($i + 1) * part).min(item.size)
				io.write!(|it| { ..it, sent })
				$i = $i + 1
			}
			Ok(r) => {
				io.write!(|it| { ..it, status: Failed("HTTP ${r.status.to_str()}") })
				return Ok({})
			}
			Err(Canceled) => return Err(Canceled)
			Err(e) => {
				io.write!(|it| { ..it, status: Failed(Str.inspect(e)) })
				return Ok({})
			}
		}
	}
	io.write!(|it| { ..it, status: Done })
	Ok({})
}

add! : Model, Ctx(Model) => Model
add! = |m, _ctx| {
	id = "f${m.next.to_str()}"
	{ ..m, next: m.next + 1, items: m.items.append({ id, name: "file ${m.next.to_str()}", size: 1_000_000, sent: 0, status: Queued }) }
}

cancel_all! : Model, Ctx(Model) => Model
cancel_all! = |m, _ctx| { ..m, items: m.items.map(|it| if it.status == Queued or it.status == Running { ..it, status: Canceled } else it) }

clear! : Model, Ctx(Model) => Model
clear! = |m, _ctx| { ..m, items: m.items.drop_if(|it| it.status == Done or it.status == Canceled) }

line : Item -> Str
line = |it| {
	pct = if it.size == 0 100 else it.sent * 100 // it.size
	"${it.name} ${pct.to_str()}% ${Str.inspect(it.status)}"
}

row : Ui(Item)
row =
	Ui.row(
		[
			Ui.text_of(line),
			Ui.button(
				"Retry",
				|it, _ctx|
					match it.status {
						Failed(_) | Canceled => { ..it, status: Queued, sent: 0 }
						_ => it
					},
			),
			Ui.show(|it| it.status == Running, Ui.task("upload", upload!)),
		],
	)

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("slots", slots!),
			Ui.row([Ui.button("Add file", add!), Ui.button("Cancel all", cancel_all!), Ui.button("Clear", clear!)]),
			Ui.each(items_lens, |it| it.id, row),
		],
	)
```

### 6.3 (c) Form

<details><summary>Round 2: <code>.tmp/conc3/apps/form.roc</code></summary>

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui

# (c) Sign-up form, round-2 API. Each field is checked by the server when it
# loses focus; a new check of a field cancels its stale one, and typing in a
# field cancels its check. "Submit" checks the fields never checked, waits
# for the checks in flight, then posts once.
Check : [Unchecked, Checking, Valid, Invalid(Str)]

Field : { name : Str, value : Str, check : Check }

Model : { fields : List(Field), submit : [Idle, Waiting, Posting, Sent, Error(Str)] }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	fields: ["username", "email", "invite"].map(|name| { name, value: "", check: Unchecked }),
	submit: Idle,
}

set : Model, Str, (Field -> Field) -> Model
set = |m, name, f| { ..m, fields: m.fields.map(|x| if x.name == name f(x) else x) }

## The server's verdict on one value.
verdict! : Io(s), Str, Str => Try(Check, [Canceled])
verdict! = |io, name, value|
	match Http.get("https://api.example.com/validate/${name}?v=${value}").send!(io, Http.as_text) {
		Ok("ok") => Ok(Valid)
		Ok(why) => Ok(Invalid(why))
		Err(Canceled) => Err(Canceled)
		Err(e) => Ok(Invalid("could not check: ${Str.inspect(e)}"))
	}

## Check one field from a handler. The key is per field, so a new check
## replaces the stale one of the same field only.
check_from_handler! : Ctx(Model), Str, Str => {}
check_from_handler! = |ctx, name, value|
	ctx.latest!(
		"check ${name}",
		|io| {
			c = verdict!(io, name, value)?
			io.write!(|m| set(m, name, |x| { ..x, check: c }))
			Ok({})
		},
	)

on_blur! : Model, Str, Ctx(Model) => Model
on_blur! = |m, name, ctx|
	match m.fields.find_first(|x| x.name == name) {
		Ok(f) if f.check == Unchecked and f.value != "" => {
			check_from_handler!(ctx, name, f.value)
			set(m, name, |x| { ..x, check: Checking })
		}
		_ => m
	}

on_input! : Model, Str, Str, Ctx(Model) => Model
on_input! = |m, name, text, ctx| {
	ctx.cancel!("check ${name}")
	set(m, name, |x| { ..x, value: text, check: Unchecked })
}

## Submit: start the checks that never ran, wait for every check, post.
submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	todo = io.read!(|m| m.fields.keep_if(|f| f.check == Unchecked))
	for f in todo {
		io.write!(|m| set(m, f.name, |x| { ..x, check: Checking }))
		# BUG BAIT: this key lives in the scope of this task, not in the
		# handler block: a blur of the same field now starts a second check
		# that does not cancel this one, and the older may land last. Also it
		# is a child of this task body: if the body returns early, it dies.
		io.latest!(
			"check ${f.name}",
			|c| {
				v = verdict!(c, f.name, f.value)?
				c.write!(|m| set(m, f.name, |x| { ..x, check: v }))
				Ok({})
			},
		)
	}
	# A task cannot wait for the model: poll.
	while io.read!(|m| m.fields.any(|f| f.check == Checking)) {
		io.sleep!(50)?
	}
	fields = io.read!(|m| m.fields)
	if fields.all(|f| f.check == Valid) {
		io.write!(|m| { ..m, submit: Posting })
		body = Str.join_with(fields.map(|f| "${f.name}=${f.value}"), "&")
		match Http.post("https://api.example.com/signup").body(Codec.bytes("application/octet-stream"), body.to_utf8()).send!(io, Http.response) {
			Ok(r) if r.status < 300 => io.write!(|m| { ..m, submit: Sent })
			Ok(r) => io.write!(|m| { ..m, submit: Error("HTTP ${r.status.to_str()}") })
			Err(Canceled) => return Err(Canceled)
			Err(e) => io.write!(|m| { ..m, submit: Error(Str.inspect(e)) })
		}
	} else {
		io.write!(|m| { ..m, submit: Idle })
	}
	Ok({})
}

on_submit! : Model, Ctx(Model) => Model
on_submit! = |m, ctx|
	match m.submit {
		# A second click while waiting or posting does nothing: `latest!`
		# would cancel a POST the server may already have, `run!` would post
		# twice.
		Waiting | Posting => m
		_ => {
			ctx.run!(submit!)
			{ ..m, submit: Waiting }
		}
	}

field_view : Ui(Field)
field_view =
	Ui.row(
		[
			Ui.text_of(|f| f.name),
			# Blur and input need the field's name to key the check, and a
			# handler in an `each` item gets a `Ctx(Field)`: its `latest!` key
			# would be in the item's block, which is fine here, but its task
			# could not write `submit` nor be awaited by `submit!`.
			Ui.text_of(
				|f|
					match f.check {
						Unchecked => ""
						Checking => "checking..."
						Valid => "ok"
						Invalid(why) => why
					},
			),
		],
	)

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.field(|m| value_of(m, "username"), |m, t, ctx| on_input!(m, "username", t, ctx), |m, ctx| on_blur!(m, "username", ctx)),
			Ui.field(|m| value_of(m, "email"), |m, t, ctx| on_input!(m, "email", t, ctx), |m, ctx| on_blur!(m, "email", ctx)),
			Ui.field(|m| value_of(m, "invite"), |m, t, ctx| on_input!(m, "invite", t, ctx), |m, ctx| on_blur!(m, "invite", ctx)),
			Ui.each(fields_lens, |f| f.name, field_view),
			Ui.button("Submit", on_submit!),
			Ui.text_of(|m| Str.inspect(m.submit)),
		],
	)

fields_lens : Lens(Model, List(Field))
fields_lens = Lens.new(|m| m.fields, |m, f| { ..m, fields: f(m.fields) })

value_of : Model, Str -> Str
value_of = |m, name| m.fields.find_first(|f| f.name == name).map_ok(|f| f.value) ?? ""
```
</details>

Proposed: `.tmp/conc3p/apps/form.roc`

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../core/main.roc",
	ui: "../ui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import ui.Ui

# (c) Sign-up form, proposed API. A field is checked while its state is
# `Checking`, by a task keyed by its value: typing (a new value, state
# `Unchecked`) cancels a stale check by data, with no key. Blur and submit only
# write `Checking`; submit then waits with `when!` until no field is checking.
Check : [Unchecked, Checking, Valid, Invalid(Str)]

Field : { name : Str, value : Str, check : Check }

Model : { fields : List(Field), submit : [Idle, Waiting, Posting, Sent, Error(Str)] }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	fields: ["username", "email", "invite"].map(|name| { name, value: "", check: Unchecked }),
	submit: Idle,
}

set : Model, Str, (Field -> Field) -> Model
set = |m, name, f| { ..m, fields: m.fields.map(|x| if x.name == name f(x) else x) }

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

## The check of one field, as a row task: its `Io` is the field.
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

submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	io.defer!(|m| if m.submit == Waiting or m.submit == Posting { ..m, submit: Idle } else m)
	fields = io.when!(|m| if m.fields.any(|f| f.check == Checking) Err(Pending) else Ok(m.fields))?
	if fields.all(|f| f.check == Valid) {
		io.write!(|m| { ..m, submit: Posting })
		body = Str.join_with(fields.map(|f| "${f.name}=${f.value}"), "&")
		next =
			match Http.post("https://api.example.com/signup").body(Codec.bytes("application/octet-stream"), body.to_utf8()).send!(io, Http.response) {
				Ok(r) if r.status < 300 => Sent
				Ok(r) => Error("HTTP ${r.status.to_str()}")
				Err(Canceled) => return Err(Canceled)
				Err(e) => Error(Str.inspect(e))
			}
		io.write!(|m| { ..m, submit: next })
	}
	Ok({})
}

on_submit! : Model, Ctx(Model) => Model
on_submit! = |m, ctx|
	match m.submit {
		Waiting | Posting => m
		_ => {
			ctx.run!(submit!)
			{ ..m, submit: Waiting, fields: m.fields.map(ask) }
		}
	}

field_view : Ui(Field)
field_view =
	Ui.row(
		[
			Ui.field(|f| f.value, |f, t, _ctx| { ..f, value: t, check: Unchecked }, |f, _ctx| ask(f)),
			Ui.text_of(
				|f|
					match f.check {
						Unchecked => ""
						Checking => "checking..."
						Valid => "ok"
						Invalid(why) => why
					},
			),
			Ui.show(|f| f.check == Checking, Ui.task_of(|f| f.value, check!)),
		],
	)

fields_lens : Lens(Model, List(Field))
fields_lens = Lens.new(|m| m.fields, |m, f| { ..m, fields: f(m.fields) })

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.each(fields_lens, |f| f.name, field_view),
			Ui.button("Submit", on_submit!),
			Ui.text_of(|m| Str.inspect(m.submit)),
		],
	)
```

### 6.4 (d) Tool mode

<details><summary>Round 2: <code>.tmp/conc3/apps/lines.roc</code></summary>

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

# (d) Tool mode, round-2 API: each line of standard input is a URL; fetch them
# concurrently (at most 8 in flight), print "status url" to standard output
# in input order, and show progress in the window.
Model : { read : U64, done : U64, failed : U64, eof : Bool, last : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { read: 0, done: 0, failed: 0, eof: Bool.False, last: "" }

window : U64
window = 8

## One line: the line to print. Never fails (a failure is a line too), so the
## await gives a plain value.
one! : Io(Model), Str => Try(Str, [Canceled])
one! = |io, url| {
	r = Http.get(url).send!(io, Http.response)
	io.write!(|m| { ..m, done: m.done + 1, failed: if r.is_ok() m.failed else m.failed + 1 })
	match r {
		Ok(res) => Ok("${res.status.to_str()} ${url}")
		Err(Canceled) => Err(Canceled)
		Err(HttpErr(e)) => Ok("ERR ${url} ${Str.inspect(e)}")
	}
}

## A sliding window of futures: spawn one per line; when 8 are in flight,
## await the oldest and print it. Order and the bound in one list, as Rust's
## `buffered(8)`. The await of a `Fut(Try(..))` is a nested `Try`.
main_task! : Io(Model) => Try({}, [Canceled])
main_task! = |io| {
	var $flight = []
	var $more = Bool.True
	while $more {
		match io.read_line!() {
			Ok(line) if line.trim() == "" => {}
			Ok(line) => {
				if $flight.len() >= window {
					$flight = print_oldest!(io, $flight)?
				}
				$flight = $flight.append(Task.spawn!(io, |c| one!(c, line.trim())))
				io.write!(|m| { ..m, read: m.read + 1, last: line })
			}
			Err(Eof) => {
				$more = Bool.False
			}
			Err(Canceled) => return Err(Canceled)
		}
	}
	io.write!(|m| { ..m, eof: Bool.True })
	# Drain. Forgetting this loop is silent: the body returns, its scope ends,
	# and the last 8 requests are canceled unprinted.
	while !$flight.is_empty() {
		$flight = print_oldest!(io, $flight)?
	}
	Ok({})
}

print_oldest! : Io(Model), List(Task.Fut(Try(Str, [Canceled]))) => Try(List(Task.Fut(Try(Str, [Canceled]))), [Canceled])
print_oldest! = |io, flight|
	match flight {
		[oldest, .. as rest] => {
			text = (oldest.await!()?)?
			io.print!(text)
			Ok(rest)
		}
		[] => Ok([])
	}

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("stdin", main_task!),
			Ui.text_of(|m| "read ${m.read.to_str()}, done ${m.done.to_str()}, failed ${m.failed.to_str()}"),
			Ui.text_of(|m| if m.eof and m.done == m.read "all done" else "last: ${m.last}"),
		],
	)
```
</details>

Proposed: `.tmp/conc3p/apps/lines.roc`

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

# (d) Tool mode, proposed API: the same sliding window (Rust's `buffered(8)`),
# with a flat `await!` and an `exit!` when the input is done.
Model : { read : U64, done : U64, failed : U64, last : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { read: 0, done: 0, failed: 0, last: "" }

window : U64
window = 8

one! : Io(Model), Str => Try(Str, [Canceled])
one! = |io, url| {
	r = Http.get(url).send!(io, Http.response)
	io.write!(|m| { ..m, done: m.done + 1, failed: if r.is_ok() m.failed else m.failed + 1 })
	match r {
		Ok(res) => Ok("${res.status.to_str()} ${url}")
		Err(Canceled) => Err(Canceled)
		Err(HttpErr(e)) => Ok("ERR ${url} ${Str.inspect(e)}")
	}
}

main_task! : Io(Model) => Try({}, [Canceled])
main_task! = |io| {
	var $flight = []
	var $more = Bool.True
	while $more or !$flight.is_empty() {
		# Print the oldest when the window is full or the input is done.
		if $flight.len() >= window or !$more {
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
					$flight = $flight.append(Task.spawn!(io, |c| one!(c, line.trim())))
					io.write!(|m| { ..m, read: m.read + 1, last: line })
				}
				Err(Eof) => {
					$more = Bool.False
				}
				Err(Canceled) => return Err(Canceled)
			}
		}
	}
	io.exit!(0)
	Ok({})
}

view : Ui(Model)
view =
	Ui.col(
		[
			Ui.task("stdin", main_task!),
			Ui.text_of(|m| "read ${m.read.to_str()}, done ${m.done.to_str()}, failed ${m.failed.to_str()}"),
			Ui.text_of(|m| "last: ${m.last}"),
		],
	)
```

### 6.5 Type probes (round 2): `.tmp/conc3/apps/probe_types.roc`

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
import pf.WebSocket

# Type-system friction probes (round-2 API).
Model : { n : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }

fetch! : Io(Model), Str => Try(Str, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
fetch! = |io, url| Http.get(url).send!(io, Http.as_text)

parse! : Io(Model), Str => Try(Str, [Canceled, Parse])
parse! = |io, s| {
	io.sleep!(1)?
	if s == "" Err(Parse) else Ok(s)
}

# P1: two annotated children with different error unions in one all!: checks.
p1! : Io(Model) => Try({}, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8, Parse])
p1! = |io| {
	_ = Task.all!(io, [|c| fetch!(c, "a"), |c| parse!(c, "b")])?
	Ok({})
}

# P2: `?` on a websocket error and an HTTP error in one task: checks.
p2! : Io(Model) => Try({}, _)
p2! = |io| {
	opened = WebSocket.connect!(io, { url: "wss://x" })?
	_ = opened.conn.send!(Text("hi"))?
	_ = Http.get("https://x").send!(io, Http.as_text)?
	Ok({})
}

# P3: a Fut of a Try: await gives a nested Try, `(f.await!()?)?`.
p3! : Io(Model) => Try(Str, _)
p3! = |io| {
	f = Task.spawn!(io, |c| fetch!(c, "a"))
	body = (f.await!()?)?
	Ok(body)
}

view : Ui(Model)
view = Ui.col([Ui.task("p1", p1!), Ui.task("p2", p2!), Ui.task("p3", |io| p3!(io).map_ok(|_| {}))])
```
