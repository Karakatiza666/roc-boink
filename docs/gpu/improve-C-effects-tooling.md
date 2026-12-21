# Improvements, area C: effects API, testing, tooling, capabilities, platform resources, maturity

Date: 2026-11-20. This is a design document. It changes no tracked file. It follows
`docs/gpu/comparison-terracotta-roc-gui.md` (called "the report" below) and covers area C of the three-way
split. Area A is the model, reactivity and composition. Area B is styling, widgets and prop typing.

## 0. Method, sources, what was verified

**Sources.**
- Ours: `README.md`; `docs/gpu/DESIGN.md` 4, 5, 8 and the implementation notes up to phase 13;
  `packages/core/{Ctx,Io,Await,TestHost,Remote}.roc`; `platforms/desktop/{main,Host,Task,WebSocket}.roc`;
  `examples/desktop/*.roc`; `tests/desktop/{sched,real,scripted,window}`; the committed `script.zig` and
  `tasks.zig` headers, which define the script language.
- Rivals: fresh clones in `.tmp/improve-C/rivals/`. I read them and ran nothing.
  - **roc-gui** at `1281c0f`: `platform/*.roc`, `docs/{testing-your-app,specifications,resource-access,getting-started,troubleshooting,observatory}.adoc`, `examples/*/specs/*.scm`, `.github/workflows/`.
  - **Terrocotta** at `d497a06`: `examples/ide`, `examples/*.roc`, `scripts/`, `CONTRIBUTING.md`, `docs/release/`.
  - Below, paths that start with `roc-gui/` or `terrocotta/` are relative to those clones.

**Type-checking.** Every proposed signature and every "after" snippet in this document type-checks with
`tools/roc/roc check` (nightly-2026-11-18-a520eed). The checks ran against stub copies of our packages in
`.tmp/improve-C/stubs/`:
- `packages/core` gains `Args.roc` and `Io.restrict`.
- `packages/dvui/Dvui.roc` gains `on_click_run`, `on_click_latest`, `on_submit_run`, `on_input_latest` and `task_or`.
- `platforms/desktop` gains `File`, `Clipboard`, `Desktop`, `Process`, `Timer`, `Sim` and `Grant`, plus a `roc_inspect` entry in its provides.

The three stub apps `apps/signup_after.roc`, `apps/notes.roc` and `apps/search_test.roc` (with the module
`apps/Search.roc`) check with no errors. They also build at `--opt=speed -j1` with both a520eed and
f25da45. `roc test` of the stub core (30 tests) and the stub dvui (36 tests) passes.

New host operations are sketched as new `Io.call!` kinds, so they need **no new hosted function and no
generic ABI**:

| Kinds | Operations |
|---|---|
| 18 | monotonic ms |
| 30–37 | files |
| 40–41 | clipboard |
| 45–47 | open, notify, env |
| 50–55 | processes |
| 60–62 | grants |
| 70–79 | `Sim` |

Every command ran in a `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 300` scope
with `TMPDIR=.tmp/tmp`. No stress tests ran.

**f25da45, tested** (section 4). In one line: on f25da45 everything checks, tests and builds, and the four
a520eed compiler bugs that have repros are gone, including the web `tasks.roc` crash at `--opt=speed`.

---

## 1. An app-facing async test runner (report #3)

### 1.1 Problem

Our async testing exists today, but only as repo infrastructure. An app author gets none of it.

- **Five entry points, none documented for users.** `<app> --script FILE` (headless and simulation),
  `<app> --run` (headless real mode), `<app> --input FILE` (the window, phase 14, in progress), plus
  `BOINK_SIM_SEED`, `BOINK_CHECK`, `BOINK_TRACE` and `BOINK_GOLDEN_WRITE`. Each is driven by a different
  `run.sh`. Seeds 1 to 20 are looped in `tests/desktop/sched/run.sh`, not in the binary.
- **The grammar is only in Zig doc comments** (`script.zig` and `tasks.zig` headers). Its powerful parts are
  invisible to an app author: `sim`, `advance`, `route`, `ws ... accept|send|close|drop`, `expect sent`,
  `expect conns`, `until`, the golden trace, and the law after every step and every task turn.
- **Assertions see only rendered text.** `tests/desktop/real/signup.txt` has to compare the text of the
  *whole window*:
  ```
  until 3000 expect text window "NameEmailAge30CountryUkrainePortugalGeorgiaI agreeSign upsent: 201"
  ```
  No step can look at the model or at what the app sent over HTTP (requests show only in the golden trace).
  There is also no compact counter check like roc-gui's `expect-task-counters`.
- **`Io.scripted` drops writes** (`packages/core/Io.roc`, `scripted`: `write!: |_, _| {}`). A
  `tests/desktop/scripted/*.roc` program can check what a task *returns*, not what it *did*.
- **Ambiguous selectors pass silently.** `click button` takes the first match, and `@n` picks by
  traversal order.

### 1.2 What roc-gui does (quoted)

`roc-gui/docs/testing-your-app.adoc`:

> Every Roc GUI executable can test itself. Both specification runners live in the host archive, so `roc
> build` links them into your application. There is no test binary, no test framework, no extra dependency,
> and nothing to add to your `app` header.

> `./my-app --host-run-spec specs/greeting.scm` … `--host-run-window-spec` … `--host-describe-specs PATH...`
> … The exit status is 0 when every step passed and 1 when one did not.

The steps a file contains decide which runner takes it: "nothing about its location or its name carries
that meaning". A spec carries its own world (`roc-gui/examples/http-workbench/specs/stale-response.scm`):

```scheme
(test "older response cannot replace a newer request"
  (grants
    (http-origin "http://127.0.0.1:38191")
    (server "fixture_server.py" 38191))
  (steps
    (replace-text (role textbox :name "Request URL") "http://127.0.0.1:38191/slow")
    ...
    (click (role button :name "Send request"))
    (await-task)
    (await-task)
    (expect-value (role textarea :name "Response body") "new")
    (expect-http-counters 0 2 2 0)))
```

From `roc-gui/docs/specifications.adoc`:
- **Interactions must match exactly one node.** "An interaction locator must resolve to exactly one live
  node. Ambiguous and missing targets fail instead of choosing one by traversal order. When a text locator
  matches nothing, the run names on standard error the texts nearest to it."
- **Counters read the production owners.** `(expect-task-counters ISSUED COMPLETED DELIVERED SUPERSEDED
  CANCELLED INTERRUPTED)`, `(expect-component-work :rendered N ...)`, `(expect-subscriptions N)`, and `_`
  for "unconstrained".
- **`(await-task)`** applies exactly one completion. `(await-ticks N)` applies N timer ticks.
  `(await-count LOCATOR N)` waits for what the app *shows*.
- **The window runner writes a JSON report.** It has steps, messages in the spec's own words, and
  screenshots. It is written "to be read by a program as well as a person", as a feedback loop for an agent.

**Where roc-gui is weaker than ours:**
- **No virtual clock and no seeded ordering.** Specs talk to real loopback servers (`(server ...)`).
  `await-task` counts completions, and its docs admit that on the window runner "this claim is weaker".
- **No render law.**
- **No golden trace of task events.**
- **No `advance`.** A 250 ms debounce is tested with real time or not at all.
- **Specs are untyped S-expressions.**

Terrocotta has **no UI-driving or async harness at all**. It relies on `expect` over pure `update`
functions (137 `expect`s in `terrocotta/examples/ide`). Its effectful `update!` paths are untested.

### 1.3 Proposal T1: promote the runner as is (do now, after phase 14)

One flag namespace, one runner choice per file, and the existing vocabulary with a few additions. No Roc
API changes.

```
<app> --boink-test FILE...              run scripts; the steps choose the host:
                                      `sim` lines: simulation; `real`: real host; window-only steps
                                      (screenshot, idle): the window loop; neither: headless engine
      --boink-seeds 0..20               simulation: every seed, steps must agree, trace golden at seed 0
      --boink-golden FILE | --boink-update   compare the trace with FILE, or write it
      --boink-report FILE.json          one record per step (line, verb, status, message, seed)
      --boink-run [-- app args]         today's --run (tool mode)
      --boink-check  --boink-trace[=FILE]  today's BOINK_CHECK / BOINK_TRACE
      --boink-help                      every flag and env var, and the script verbs
      --                              everything after goes to init! untouched
```

The `--boink-` prefix also fixes a real collision. Today a tool app that takes its own `--run` or `--script`
argument cannot get it. In roc-gui, "The host rejects unknown arguments" in its namespace
(`roc-gui/docs/troubleshooting.adoc`).

**Script additions** (all small; each reads existing host state):

| Verb | Reads | Why |
|---|---|---|
| `expect model "substring"` / `expect model = "exact"` | a new provided `roc_inspect: Box(Model) -> Str` (`Str.inspect`). Checked: adding `inspect_for_host = \|b\| Str.inspect(Box.unbox(b))` to the stub platform's provides checks and builds at speed | assert state, not the concatenated window text |
| `expect requests ["GET http://a.test/?q=roc"]` | the sim's kind-1 log (it already traces `request ...`) | "the stale request never went out", without a golden trace |
| `expect counters started=N canceled=N stale=N defers=N writes=N` (any subset) | the task layer's counters (`applied`, `stale`, `misuse` already exist) | roc-gui's `expect-task-counters`, by name, not by position |
| `click text "Sign up"` | text locator: exact text of a node with that handler | no `Dvui.id` needed for the common case |
| (rule) an interaction step whose selector matches 2+ handler nodes fails unless `@n` is given | `script.zig`'s matcher | roc-gui's exactly-one rule; ends silent wrong-target clicks |
| (diagnostic) on a miss: print the 5 nearest ids/classes/texts in scope | the tree | roc-gui's "texts nearest to it" |
| `route ...` in `real` mode | intercept kind 1 for that URL in the host | real-mode tests of an app without starting `servers.py`; roc-gui needs a Python fixture server per spec |
| `stdin "..."`, `env NAME "v"`, `file PATH "content"` | world lines (stdin exists in the 8.2 sketch); files after section 5 | fixtures for the new resources, like roc-gui's `(grants (directory copy ...))` |
| `screenshot NAME` (window runner) | phase 14 already writes `.tmp/screens/` | the agent loop roc-gui sells |

**App code: none.** The test is a text file next to the app.

**The search example as an app-author test.** It is the same file as today, with the new verbs:

```
# tests/search.txt   run: ./search --boink-test tests/search.txt --boink-seeds 0..20
args "http://a.test"
sim
route GET http://a.test/?q=ro 200 "roc\nrocket" 40
route GET http://a.test/?q=roc 200 "roc-lang" 120
type #query "ro"
advance 100
type #query "roc"          # the "ro" load is canceled in its sleep: no request
advance 370
expect text #hits "roc-lang"
expect requests ["GET http://a.test/?q=roc"]
expect counters started=3 canceled=1
expect model "query: \"roc\""
```

**Cost.**
- `main.zig`: argument parsing, a seed loop, and an exit code per file.
- `script.zig`: about 6 verbs, the ambiguity rule and the diagnostic.
- `tasks.zig`: a request log, the counters and the real-mode route intercept.
- Platform: one provides entry.
- Docs: a `docs/DESKTOP-TESTING.md`.

That is about 2–3 days. **Compatibility.** No web change; the block platform is not touched. Every
existing script keeps working, except where a selector was ambiguous and silently took the first match.
That is the point of the rule; a migration pass adds `@0`.
**Risk.** Low. `script.zig`/`main.zig` are being edited by phase 14 *now*, so this must wait until phase 14
lands. **Recommendation: do now (right after phase 14), P1.**

### 1.4 T2: "a scripted `Io` that applies writes" in pure Roc (no: it cannot work as asked)

A task is `Io(s) => Try(..)`, an **effectful** function. `expect` is pure: `roc test` cannot call a `=>`
function, and Roc has no mutable cell.

So an `Io` built in a test cannot carry the model between `write!` and `read!`:
- `write!` returns `{}`, and the only state it could update is a `var`.
- "A `var` is reassignable only inside the function that declared it, so a lambda cannot mutate it" (the
  Roc reference).

This is why `TestHost.run_task!` works only for `Await` tasks (whose *result* is the write) and is itself `=>`.

The ways out all need a host:
- (a) Make `Io` a free monad (a data structure the test interprets). That means rewriting every task in
  every example. No.
- (b) A hosted cell (`Cell.new!/get!/set!`) in a test platform. That is still a `main!` program, not
  `roc test`. It is a weaker copy of the simulation host we already have.
- (c) Run the task in the real scheduler: T1 or T3.

**Recommendation:** keep `Io.scripted` for what it is good at: pure-ish task logic (parsing, which URL,
error mapping). Rename its doc to say "writes are dropped; to test writes use `--boink-test`". Do not add a
second simulator. **No.**

### 1.5 Proposal T3: typed tests in Roc, run by the simulation host (later, P3)

The script driver becomes a `pf.Sim` module. A test is a **task node** beside the app's view: its sleeps
are the virtual clock (`advance`), and its UI steps run on the main stack between turns. The assertions are
ordinary Roc. This needs the app's model and view in a module, so that the app file and the test file
share them. That structure is good anyway, and Roc apps import local modules.

The module is `.tmp/improve-C/stubs/platforms/desktop/Sim.roc`, checked:

```roc
Sim :: [].{
	Route : { method : Str, url : Str, status : U16, body : Str, after_ms : U64 }
	route! : Io(s), Sim.Route => {}
	advance! : Io(s), U64 => Try({}, [Canceled])          # = io.sleep! on the virtual clock
	click! : Io(s), Str => {}
	type! : Io(s), Str, Str => {}
	submit! : Io(s), Str => {}
	text! : Io(s), Str => Str
	requests! : Io(s) => List(Str)
	check! : Io(s), Str, Bool, Str => {}
	expect_eq! : Io(s), Str, a, a => {} where [a.is_eq : a, a -> Bool]
}
```

The test app is `stubs/apps/search_test.roc`, checked and built at `--opt=speed` with both compilers:

```roc
view : View(Model)
view = Dvui.window([Dvui.title("search test")], [Search.view, Dvui.task("test", test!)])

test! : Io(Model) => Try({}, [Canceled])
test! = |io| {
	Sim.route!(io, { method: "GET", url: "http://a.test/?q=roc", status: 200, body: "roc-lang", after_ms: 120 })
	Sim.type!(io, "#query", "ro")
	Sim.advance!(io, 100)?
	Sim.type!(io, "#query", "roc")
	Sim.advance!(io, 249)?
	Sim.expect_eq!(io, "still waiting", Sim.text!(io, "#hits"), "searching...")
	Sim.advance!(io, 121)?
	Sim.expect_eq!(io, "hits", Sim.text!(io, "#hits"), "roc-lang")
	Sim.expect_eq!(io, "one request", Sim.requests!(io), ["GET http://a.test/?q=roc"])
	Sim.expect_eq!(io, "model", io.read!(|m| m.query), "roc")
	Ok({})
}
```

A type-check finding: `Str.inspect` needs no `to_inspect` clause in a `where` (the first stub had one and
was rejected for `Str` and `List(Str)`); `is_eq` is enough.

**Pros.**
- The tests are typed.
- The model can be read directly (`io.read!`).
- Helpers and loops are plain Roc (a table of cases is a `for`).
- Tasks and the test share one scheduler, so the seeds, the law and the trace apply unchanged.

**Cons.**
- A driver step from a fiber must run on the main stack: `callOnMain` exists (phase 10), plus a settle
  before the test resumes.
- A failing `check!` cannot stop the run through `?`; it records the failure.
- It requires the module split.

**Cost:** about 3 days in `tasks.zig`/`script.zig` (kinds 70–79 call the existing step functions), plus a
docs chapter. **Compatibility:** desktop only. **Risk:** medium (the driver runs inside the system under
test). **Recommendation: later, P3, after T1 has users.** Its whole host side is T1's verbs, so T1 is not
wasted.

### 1.6 Smaller testing items

- **`expect` inside tasks.** An inline Roc `expect` in a task reports and keeps running in dev builds. Make
  the sim count failed inline expects (`roc_expect_failed` is already a host symbol) and fail the script.
  Cost: hours. **Do now, with T1.**
- **Monkey mode** (our own idea, not a rival's). `--boink-monkey SEED STEPS` fires random events at random
  handler nodes, types random text, advances random times, and checks the law and the debug checks after
  every step. Write-mode promise breaks (report section 6) and R7/R9 bugs show up without anyone writing a
  script. Cost: about 1 day on top of T1. **Later, P2**; it is the cheapest way to find
  `on_*_shape`/`on_input_at` misuse until area A's fix lands. (`on_input_at` and the rest of the `on_at`
  family left `Html` in WRITES W6, 2026-11-24: write labels, `.writes("path")`, replace them.)
- **Per-example specs, as roc-gui keeps them** (`examples/<app>/specs/`). Move each app's script next to
  it (`examples/desktop/search.test.txt`) so that it documents the app. **With T1.**

---

## 2. One effect style in app code (report #4)

### 2.1 Problem

The desktop examples use three effect spellings:

1. **Curried reply effects.** `examples/desktop/signup.roc:87`:
   ```roc
   submit! : Model, Ctx(Model) => Model
   submit! = |m, ctx| {
   	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\",\"country\":\"${m.country}\"}"
   	ctx.post!("${m.api}/signup", body.to_utf8(), |r| |s| match r {
   		Ok(resp) => { ..s, status: "sent: ${resp.status.to_str()}" }
   		Err(_) => { ..s, status: "network error" } })
   	{ ..m, status: "sending" }
   }
   ```
2. **A handler with a Ctx that only starts a task** (`checks.roc:89`, `search.roc:78`, `chat.roc:192`):
   `on_click_with(|m, ctx| { ctx.run!(submit!); { ..m, submit: Waiting } })`.
3. **Task nodes** (`task`, `task_of`, `load`).

Spelling 2 is boilerplate: the handler exists only to call `ctx.run!` and return the "pending" model.
Three apps also take a `Ctx` they never use (`uploads.roc:93,99,105`, `ticker.roc:170,180`:
`add! = |m, _ctx| ...` with `on_click_with`); a plain `on_click` would do.

### 2.2 What rivals do

roc-gui `platform/Action.roc:53-59`:

```roc
## Accept `pending` before running `run` on a worker. `resolve` receives the
## state immediately before completion (`prev_state`) and the worker result. ...
## Removing the owning component cancels the task ...
task : { pending : a, run : (() => result), resolve : (a, result -> Action(a)) } -> Action(a)
keyed_task : { key : Str, pending : a, run : (() => result), resolve : (a, result -> Action(a)) } -> Action(a)
cancel : a, Str -> Action(a)
```

Terrocotta (`terrocotta/examples/ide/ui/Editor.roc:108`), inside `update!`:

```roc
Task.spawn_with!(input, || FileLoaded(opened.id, workspace.read_text!(path)), map_msg)
```

It then needs a `FileLoaded` branch that checks staleness by hand (`Editor.roc:240-262`).

roc-gui's `run` is one worker thunk with no access to state. A multi-step flow is a chain of `resolve`
hops, each re-issuing a task with a generation guard (`system-monitor/Monitor.roc:89-110`, report 2.4).
Ours is better there: one task writes as it goes (`io.write!`), and a stale task's writes are dropped by
ownership (R6, R7). roc-gui's *handler shape* is the part worth copying: `pending` next to the work.

### 2.3 Proposal

Add four `Dvui` attributes (in `.tmp/improve-C/stubs/packages/dvui/Dvui.roc`, checked):

```roc
## A click writes `pending` at once (the handler's write), then starts `task!`,
## owned by this node's block: it sees the pending write (R4).
on_click_run : (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
on_click_run = |pending, task!| On("click", 0, With(|s, _, _, _, ctx| {
	ctx.run!(task!)
	pending(s)
}))

on_click_latest : Str, (s -> s), (Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
on_submit_run : (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
on_input_latest : Str, (Str, s -> s), (Str, Io(s) => Try({}, [Canceled, ..e])) -> Attr(s)
```

`on_input_run` (not keyed) is left out on purpose. Per-keystroke work almost always wants "latest wins", so
the keyed form is the only one offered. Hand-made `on_input_with` stays for the rest.

**Before:** the `ctx.post!` above (16 lines, curried reply, `Ctx` in the signature).
**After** (`stubs/apps/signup_after.roc`, checked, built at speed):

```roc
Dvui.button([Dvui.id("submit"), Dvui.disabled_of(|m| !valid(m)),
	Dvui.on_click_run(|m| { ..m, status: "sending" }, submit!)], [Dvui.text("Sign up")]),

submit! : Io(Model) => Try({}, [Canceled])
submit! = |io| {
	m = io.read!(|x| x)
	body = "{\"name\":\"${m.name}\",\"email\":\"${m.email}\"}"
	status =
		match Http.post("${m.api}/signup").body(Codec.bytes("application/octet-stream"), body.to_utf8()).send!(io, Http.response) {
			Ok(resp) => "sent: ${resp.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "network error"
		}
	io.write!(|s| { ..s, status })
	Ok({})
}
```

**Before** (`search.roc:76-90`):

```roc
Dvui.on_input_with(|s, m, ctx| {
	ctx.latest!("search", |io| {
		hits = search!(s, io)?
		io.write!(|x| { ..x, other_hits: hits })
		Ok({})
	})
	{ ..m, other: s }
})
```

**After:**

```roc
Dvui.on_input_latest("search", |s, m| { ..m, other: s }, |s, io| {
	hits = search!(s, io)?
	io.write!(|x| { ..x, other_hits: hits })
	Ok({})
})
```

The behaviour is the same (a new input cancels the running task under the key). What goes away is the
`Ctx` parameter and the nested block that existed only to return `pending`.

**Docs order** (the user-facing desktop guide, phase 17):
1. Pure handlers.
2. Task nodes (`task`, `task_of`, `load`): "work that follows the model".
3. `on_*_run`/`on_*_latest`: "work a user starts".
4. `Task.*` combinators.
5. `on_*_with` + `Ctx`: the general escape hatch.

The reply effects (`ctx.get!`, `post!`, `after!`, `debounce!`) move to a "web compatibility" appendix.

**Retire curried reply effects?** No.
- Eleven web examples use them (`copies`, `fetch` ×5, `debounce`, `upload`, `blocks`, `stress` ×4,
  `promises`, `review`, `navigation`, `calculator`). On the block platform they are the *only* async
  path that writes the model.
- The block platform's `access!` is `crash "this platform does not run Io tasks yet"`
  (`platforms/web/main.roc:110`), so any `Io` task that reads or writes crashes there.
  *(Done since: phase 18, part "Html task handlers" (DESIGN.md, implementation notes) gives the
  block platform `Io` tasks; the reply effects stay for the web examples that use them.)*

So: keep them; stop using them in desktop examples (`signup.roc` is the only one); do not add a third
uncurried spelling (`|r, s| ...`). It would cost about 10 lines and be one more thing to learn.

**Web (block platform).** `Html` must **not** get `on_click_run` before phase 18. It would type-check and
then crash at the task's first `read!`/`write!`. *(Done: phase 18, part "Html task handlers"
(DESIGN.md, implementation notes). `Html` has the four handlers and the task nodes; the block platform
answers `access!` with the hosted `Host.access!` and the 100 + k kinds in the runtime over JSPI.)*

Phase 18 needs two pieces on the block platform:
- an `access!` that applies a reply *now* (a hosted "apply reply" call, like reply effects already do at
  reply time);
- `Io.of_task` kinds 100+k answered by its `await_for` (JSPI).

Then `Html` re-exports the same four attributes unchanged. A cheaper intermediate step for the web is
`on_click_await` (exists, `Html.roc:84`), whose `Await` task gives one write at the end.

**Cost.** About 30 lines in `Dvui.roc`, an example change (`signup.roc`), tests (TestHost `tasks()` after
a `fire_on`), and a sim script line. Half a day. **Risk.** None for the engine: they are `With` handlers
like today's. **Recommendation: do now, P1.** Also change the `|m, _ctx|` handlers in `uploads`/`ticker`
to `on_click`.

---

## 3. Capabilities

### 3.1 Problem

Any handler with a `Ctx` and any task with an `Io` may use any host operation: HTTP to any origin, stdio,
exit, and (after section 5) files and processes. An app's dependency package that receives an `Io` gets
all of it. That is fine for a first release and bad for a package ecosystem.

### 3.2 What rivals do

**roc-gui** has unforgeable handles from an `Access` given to `init`. `platform/Access.roc`:

```roc
## The authority an application is handed at startup. It is the only way to
## reach a host resource: every acquisition is a question asked of it, and the
## host answers with a handle only for what it has granted. An application
## cannot produce one ...
Access :: Resource.Access.{
	pick_directory! : Access => Try(Files.Choice(Files.Selection), Files.FileErr)
	http! : Access => Try(Http.Client, Http.HttpErr)       ## granted by `--host-cap-http-origin`
	process! : Access => Try(Process.Grant, Process.ProcessErr)
	...
```

`Program.Config.init : Access -> state` (`platform/Program.roc`). Development grants are flags
(`--host-cap-dir`, `--host-cap-http-origin`, `--host-cap-process local-shell`, ...) and spec `(grants ...)`.
`docs/resource-access.adoc` puts the reasoning plainly: "An application can only do what it has been given";
"Dropping is choosing too"; and its own cost list: "You have to thread grants through your application
state ... Development and automation need grants with nobody present". There is a trusted "App access"
surface for revoking grants.

**Terrocotta** declares permissions in `configure`, and handles come from `io`
(`terrocotta/examples/ide/main.roc:20-32`, `App.roc:84-93`):

```roc
		.with_permission(Directory("examples/ide", ReadWrite))
		.with_permission(ClipboardRead)
		.with_permission(ClipboardWrite)
...
		workspace = io.files().open_dir!(workspace_dir)?
		editor = Editor.init!(workspace, io.clipboard(), assets, "index.html")?
```

The handle (`Files.Dir`) is then passed to a component, which can reach only that directory.

### 3.3 Options

| | What | Cost | Web | Value |
|---|---|---|---|---|
| A1 | Status quo, documented: "`Io` is full authority; review what you pass it" | 0 | same | none |
| **A2** | **Runtime attenuation: `Io.restrict(io, allow) -> Io(s)`.** Masks call kinds by group; a denied op answers status 3 without reaching the host; children inherit it | ~40 lines of core Roc, no host work (checked: `stubs/packages/core/Io.roc`) | identical (pure Roc over `call!`) | medium: a library gets a narrowed `Io`; this is attenuation, not unforgeability |
| B | **Handles for the file system** (`Grant.Dir` from `pick_dir!`/`data!`/drop; no path API) | part of section 5; host keeps a handle table | n/a (desktop) | high for files; matches both rivals |
| C | roc-gui-style `Access` to `init!` and every acquisition | breaks every app header (`init! : Str, Ctx(Model) => Model` changes), Access threaded through state, a trusted grants UI, `--boink-cap-*` flags | breaks web apps unless the block platform passes a dummy | high, but its cost is roc-gui's whole doc chapter |
| D | Terrocotta-style manifest (`--boink-allow net=api.example.com,files=~/Documents`) checked by the host | host-side allow-list per kind group; one flag | n/a | low: authority stays ambient inside the app |

A2 sketch (checked):

```roc
Allow : { net : Bool, stdio : Bool, files : Bool, processes : Bool, desktop : Bool }

restrict : Io(s), Io.Allow -> Io(s)
restrict = |io, allow| {
	call!: |kind, n, text, bytes|
		if allowed(allow, kind) (io.call!)(kind, n, text, bytes)
		else { status: 3, num: 0, text: "denied: ${kind.to_str()}", body: [] },
	write!: io.write!,
	model!: io.model!,
	start!: |key, child!| (io.start!)(key, |c| child!(Io.restrict(c, allow))),
}

# app code
lib_io = io.restrict({ net: Bool.True, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False })
_ = Http.get("https://fmt.example.com/?q=x").send!(lib_io, Http.as_text) ? |e| FmtErr(e)
```

**Limits of A2.**
- `pf.Task` and `pf.WebSocket` call `Host.*` directly, so `Task.spawn!` children keep the restriction only
  because they get the same `io`.
- `WebSocket.connect!` must check its `Io` (it takes one) before calling `Host.ws!`. One line.
- A library could still import `pf.WebSocket` and call it with the `Io` it was given. That is fine: that
  `Io` is restricted.

B sketch (checked, `stubs/platforms/desktop/Grant.roc`):

```roc
Grant :: [].{
	Dir :: { id : U64, write : Bool }.{
		sub : Grant.Dir, Str -> Grant.Dir
		read_text! : Grant.Dir, Io(s), Str => Try(Str, [NotFound, Denied, Canceled])
	}
	pick_dir! : Io(s) => Try([Picked(Grant.Dir), Dismissed], [Canceled])
	data! : Io(s) => Grant.Dir
}
```

`Grant.Dir` is opaque (`::`) and declared in the platform, so an app cannot build one from a number.

**Recommendation.**
- **A2: later, P3.** It is cheap and web-compatible, but it is worth doing only once a package ecosystem
  exists.
- **B: decide when files land (section 5).** I recommend the ambient path API first (`File.read!(io,
  path)`), because tool mode and CLI-like desktop apps need arbitrary paths from `argv`. Grants for the
  chooser and drop paths can follow later as a variant of the same functions.
- **C and D: no for now.** C changes the app contract shared with web; D adds a list nobody reads (roc-gui's
  chapter argues exactly this).
- **Do now:** rename the dev flags `--boink-*` (T1) so that any future `--boink-cap-*` fits.

---

## 4. Pinning the compiler to nightly f25da45 (tested)

**Setup.**
- Downloaded `roc_nightly-linux_x86_64-2026-11-15-f25da45.tar.gz` (sha256 `98636034…e994`) into
  `.tmp/improve-C/roc-f25da45/`.
- First run: a capped copy of `tests/desktop/check.sh` (`.tmp/improve-C/scripts/check-capped.sh`, which
  writes to `.tmp/` instead of `build/desktop-check/` so it does not touch the other session's outputs),
  `roc test packages/core/main.roc`, and the web `examples/counter_l3/app.roc` and `examples/tasks_l3/app.roc` through
  `scripts/roc-build-app.sh` at `dev` and `speed`.
- Every command was capped and `-j1`. Scripts: `.tmp/improve-C/scripts/f25-all.sh` and `f25-tree.sh`;
  logs in `.tmp/improve-C/out/`.

**Run 1, the repo as is.** Every command "fails" only because each header pins `roc:
"nightly-2026-11-18-a520eed"`. f25da45 prints a `roc version mismatch` warning and exits 2. There are 0
errors anywhere. All 12 archives and both wasm files were produced.

**Run 2, a copy with the pins changed** (`.tmp/improve-C/tree/`, 8 headers, `sed` to f25da45; the tracked
files are untouched):

| Check | a520eed (current) | f25da45 |
|---|---|---|
| `roc check` 12 desktop examples | clean (DESIGN phase 13) | **12 clean** |
| `roc test` dvui / unit / platform / 7 examples | pass | **36 / 46 / 27 / 47–48 each, all pass** |
| `roc build --opt=speed -j1` 12 desktop examples | 12 (with the bug-1 workaround) | **12** |
| `roc test packages/core/main.roc` | pass | **26 pass** |
| `tests/desktop/scripted` (built and run, output equals golden) | pass | **ctxtask, tasktest, whentest OK** |
| web `counter.roc` speed / dev | OK / **fails** (`initial_memory_too_small (needs 1070784, configured 0)` with `--wasm-memory=0`) | **OK / OK** |
| web `tasks.roc` speed / dev | **SIGSEGV** (bug 3) / fails (same memory error) | **OK / OK** |
| repro 1 `lir_gen` (`--opt=speed`) | **exit 139** | **builds** |
| repro 2 `List.map` over closures (runtime) | **"hit a runtime error"** | **prints `[2.0]`** (correct) |
| repro 3 `lambda_solve` | **exit 139** | **builds** |
| repro 4 boxy lowering (`dev`) | **exit 133** | **builds** |
| repro 6 (`roc check` comptime recursion) | not run (borderline stress case; DESIGN says f25da45 crashes too) | not run |

The a520eed column for repros and web came from the same harness (`out/a520-base/`). The web `dev` memory
failure on a520eed may be unrelated to the bugs: web builds normally use `speed`/`size`. f25da45 may simply
not validate the memory configuration.

**Not verified.**
- I did not link f25da45-built archives with the Zig host and run `desktop-test-{engine,sched,real}`. The
  host tree is being edited by phase 14, and those steps rebuild it.
- The `Str` and `List` builtin ABI that the host relies on (`roc_alloc` and the RocStr layout) did not
  change between two nightlies three days apart in a way `roc build` would show. A runtime run is still the
  real proof.

**Proposal.**
1. Set `.roc-version` to `2026-11-15-f25da45`. `scripts/fetch-tools.sh` already follows it.
2. Run `roc fmt` (or `sed`) over the 8 `roc:` header pins: core, dvui, html, both platforms, the
   repros' `pf`.
3. Run the whole matrix: `zig build test e2e-web desktop-test-engine desktop-test-sched desktop-test-real
   desktop-check`.
4. Keep the bug-1 workaround in `Task.spawn!` (harmless), but mark bugs 1–4 "absent on f25da45" in
   `roc-compiler-bugs.md`. Keep `-j1`.
5. The upstream issues stay open (they are regressions).
6. Add a small `scripts/nightly-compat.sh <nightly>`: download into `.tmp/`, run the copy-and-repin check
   above, print the table. This is roc-gui's daily "Nightly compatibility" workflow
   (`roc-gui/.github/workflows/nightly.yml`, cron, files an issue). Without CI, run it by hand before any
   pin move.

**Cost.** One hour plus one full test run (the window and real tests may take 15 minutes).
**Compatibility.** Release headers then name f25da45; web users must use that nightly too. Terrocotta pins
it too (`terrocotta/.roc-version`).
**Risk.**
- A host-side difference that only a runtime test shows.
- Losing a520eed-only fixes we rely on. None found: everything checks and tests the same.
- Phase 14 must land first, or the pin move goes in its own commit with a full rerun.

**Recommendation: do now, P0**, as a separate commit after phase 14, gated on the full `zig build` matrix.

---

## 5. Platform resources (breadth)

### 5.1 What exists

| Resource | Ours (desktop) | roc-gui | Terrocotta (via roc-ray) |
|---|---|---|---|
| HTTP(S) | `Http.send!`, abort on cancel, redirects, CA bundle | `Http.Client.send!` (origin grant, `Config` with `timeout_ms ?? 30_000`, `max_response_bytes ?? 1 MiB`, `max_redirects ?? 3`) | none |
| WebSocket | `pf.WebSocket` (roc-websocket) | TCP only (`Tcp.roc`) | none |
| stdio, exit | `read_line!`, `print!`, `eprint!`, `exit!` | none | none |
| Files read/list | **none** | `Files.Dir.Read.list!/read!/open_dir!`, `File.Read.read!` | `io.files().open_dir!`, `read_text!`, `write_text!` |
| File write | **none** | only `app_data` `ReadWrite.write_utf8_atomic!` | `write_text!` in a granted dir |
| Watch | **none** | `Files.Watch.next!`, `cancel!` (also `Sqlite.Db.watch!`) | none |
| Pickers, drop, recents | **none** | `pick_file!`, `pick_directory!`, `drop_target`, `recent!`, `remember_file!` | none |
| Clipboard | DVUI widget copy/paste only | `Clipboard.Handle.read_text!/write_text!` | `Window.Clipboard`, permission-gated |
| Process | **none** | PTY: `Process.Grant.spawn!`, `Pty.read!/write!/resize!/cancel!` (fixed profiles only) | none |
| SQLite | none | read-only `Sqlite.open_read!`, `query!`, `page!`, `watch!` | none |
| Audio | none | `Audio.Output.load!`, `Track.play!/pause!/seek!/status!` | sounds via roc-ray |
| HID | none | `Device.Grant.discover!/connect!`, `Connection.transact!` | none |
| System monitor | none | `SystemMonitor.Sampler.sample!` | none |
| Assets | `image(path)`, `font_face(family, path)` (paths at runtime) | `Assets.Store` with manifest | `Assets.open!`, store fonts |
| Appearance | `theme_of` (app chosen) | `Appearance.current!`, `next_change!`, `prefer!` | themes |
| Open URL, notify, env | none | none | none |

### 5.2 What matters for desktop apps, in priority order

1. **Files** (P2): read, atomic write, list, watch, open and save choosers, an app data directory. No
   desktop app class (editors, viewers, tools, settings) works without them.
2. **Open a URL or a file in its default app, and environment variables** (P2): trivially cheap and needed
   by every "Help", "Open in browser" and config path.
3. **Process `run!`** (P3): CLI front-ends (git, build tools). Streaming `spawn!` and PTY are later.
4. **Clipboard text** (P3): a "Copy" button. DVUI's text widgets already handle editing shortcuts.
5. **Desktop notifications** (P3).
6. **Appearance (system dark mode) as a subscription** (P3, partly area B): `Desktop.appearance!`, plus
   `next_appearance!` in a task, as roc-gui's `Appearance.next_change!`.
7. **Embedded assets** (P2, with release, section 9): `import "Inter.ttf" as inter : List(U8)` then
   `Dvui.font_bytes("Inter", inter)`, so a release is one binary.
8. **No for now:** SQLite (a C dependency for a niche; a pure-Roc or host package can come later), audio,
   HID, system monitor (`/proc` through `File.read!` is enough), PTY.

### 5.3 API sketches (all type-checked in `.tmp/improve-C/stubs/platforms/desktop/`)

They follow `pf.WebSocket`'s shape: platform modules whose functions take the task's `Io(s)`.
- Waits (disk, chooser, child exit, watch) are cancellation points.
- Cancel aborts what can be aborted:
  - the watch is removed;
  - the child gets SIGTERM, then SIGKILL after 2 s;
  - an atomic write that has not renamed leaves the old file.
- Disk IO runs on the HTTP pool's threads, so a frame never blocks on a slow disk.

```roc
File :: [].{
	Err : [NotFound(Str), Denied(Str), FileIo(Str), BadUtf8, Canceled]
	Entry : { name : Str, kind : File.Kind, size : U64, modified_ms : I64 }
	Change : [Created(Str), Modified(Str), Removed(Str), Overflow]
	Filter : { label : Str, extensions : List(Str) }
	read! : Io(s), Str => Try(List(U8), File.Err)
	read_text! : Io(s), Str => Try(Str, File.Err)
	write! : Io(s), Str, List(U8) => Try({}, File.Err)        ## atomic: temp, fsync, rename
	write_text! : Io(s), Str, Str => Try({}, File.Err)
	list! : Io(s), Str => Try(List(File.Entry), File.Err)
	next_change! : Io(s), Str => Try(File.Change, File.Err)    ## loop it in a task node
	pick_open! : Io(s), List(File.Filter) => Try([Picked(Str), Dismissed], File.Err)
	pick_save! : Io(s), Str, List(File.Filter) => Try([Picked(Str), Dismissed], File.Err)
	data_dir! : Io(s) => Str                                   ## $XDG_DATA_HOME/<app>
}
Clipboard :: [].{
	text! : Io(s) => Try(Str, [Empty, Unavailable(Str), Canceled])
	set_text! : Io(s), Str => {}
}
Desktop :: [].{
	open! : Io(s), Str => {}                                   ## xdg-open
	notify! : Io(s), Str, Str => {}
	env! : Io(s), Str => Try(Str, [NotSet])
}
Process :: [].{
	Cmd : { program : Str, args : List(Str), stdin ?: List(U8), cwd ?: Str }
	Output : { code : I32, stdout : List(U8), stderr : List(U8) }
	run! : Io(s), Process.Cmd => Try(Process.Output, Process.Err)    ## cancel kills the child
	spawn! : Io(s), Process.Cmd => Try(Process.Proc, Process.Err)    ## owned by the current scope
	Proc :: { id : U64 }.{ read_line!, write!, wait! }
}
```

The app in `stubs/apps/notes.roc` (checked, built at speed) uses all of them. Its key parts are below. A
file watch is just a keyed task node: changing the path ends the old watch, and hiding the pane stops it.
Neither rival can say that without a handle and a `cancel!`.

```roc
Dvui.button([Dvui.on_click_run(|m| m, open!)], [Dvui.text("Open")]),
Dvui.text_area([Dvui.value_of(|m| m.text), Dvui.on_input_latest("autosave", |t, m| { ..m, text: t }, autosave!)]),
Dvui.task_of(|m| m.path, watch!),

autosave! : Str, Io(Model) => Try({}, _)
autosave! = |text, io| {
	io.sleep!(1_000)?                        # the debounce: the next key cancels this
	path = io.read!(|m| m.path)
	if path != "" {
		File.write_text!(io, path, text) ? |e| SaveErr(e)
		io.write!(|m| { ..m, saved: text, status: "saved" })
	}
	Ok({})
}

watch! : Str, Io(Model) => Try({}, _)
watch! = |path, io| {
	if path == "" {
		return Ok({})
	}
	while Bool.True {
		match File.next_change!(io, path) {
			Ok(Modified(_)) => {
				text = File.read_text!(io, path) ? |e| FileErr(e)
				io.write!(|m| if (m.text == m.saved) { ..m, text, saved: text } else { ..m, status: "changed on disk" })
			}
			Ok(_) => {}
			Err(Canceled) => return Err(Canceled)
			Err(e) => return Err(FileErr(e))
		}
	}
}
```

(A type-check note for the docs: a `while Bool.True` loop with no value after it is accepted as the
function's end. A trailing `Ok({})` after it is an "unreachable code" warning, which fails `check.sh`.)

**Cost.**
- Files: about 3–4 days. `tasks.zig` kinds 30–37 on the pool, inotify on the IO thread, the portal or GTK
  chooser through `dbus-send`/`zenity` as a first cut. DVUI has `tiny-file-dialogs`, but it is turned off
  in our build (`9.1`).
- Desktop: half a day (`posix_spawn` of `xdg-open`, `notify-send`, `getenv`).
- Process `run!`: 1–2 days.
- Clipboard: half a day (SDL3 has `SDL_GetClipboardText`).

Each needs sim support (a `file` world line, a fake chooser answer) to be testable (section 1.3).

**Compatibility.** Desktop-only modules (`pf.File`), so web apps are unaffected. Core `Io` does not grow.
**Risk.** Low per item; the chooser is the fiddly one (portal availability). **Recommendation:**
- Files and Desktop: P2, right after phase 14/15.
- Process and Clipboard: P3.
- The rest: no.

---

## 6. Timers and subscriptions

### 6.1 Problem

We have five timer spellings:
- `Dvui.every(ms, |t, s| ..)`: a view node; each tick is a model write and a refresh.
- `io.sleep!`.
- `ctx.after!(ms, reply)`.
- `ctx.debounce!(key, ms, reply)`.
- `io.latest!(key, |c| { c.sleep!(ms)?; .. })`.

Two gaps:
- **A periodic task drifts.** `while True { io.sleep!(1000)?; tick }` adds each tick's work to the period.
- **The wall clock is the only clock.** Kind 5 is `CLOCK_REALTIME`, so a periodic task cannot compute
  deadlines safely across clock changes.

### 6.2 What roc-gui does

`platform/Timer.roc`:

```roc
## Create a periodic subscription. The interval is 1..60,000 milliseconds.
## Exactly one `next!` call may wait at a time, so backpressure is bounded
## without buffering ticks.
start! : { interval_ms : U64 } => Try(Handle, TimerErr)
Handle := Resource.Timer.{ next! : Handle => Tick, cancel! : Handle => CancelResult }
```

The app keeps the handle, re-issues a task per tick, and guards by generation (report 2.4). Specs drive it
with `(await-ticks N)` and count live handles with `(expect-subscriptions N)`. Terrocotta has no timers:
"Terrocotta currently has no managed effect or subscription abstraction" (`docs/architecture.md`). Frames
drive time.

### 6.3 Proposal

A `pf.Timer` module with no handle; ownership does the cancel. It is checked in `stubs/platforms/desktop/Timer.roc`:

```roc
Timer :: [].{
	## Run `tick!` every `ms` until it fails or the task is canceled; a late tick
	## is skipped, not queued.
	every! : Io(s), U64, (U64, Io(s) => Try({}, [Canceled, ..e])) => Try({}, [Canceled, ..e])
	## `ctx.debounce!` for tasks: `io.latest!` plus a sleep.
	debounce! : Io(s), Str, U64, (Io(s) => Try({}, [Canceled, ..e])) => {}
}
```

It also needs **kind 18: monotonic ms**. In the simulation that is the virtual clock.

**Before:** a drifting loop. **After:**

```roc
Dvui.task_or("clock", clock!, |err, m| { ..m, status: Str.inspect(err) }),

clock! : Io(Model) => Try({}, [Canceled])
clock! = |io| Timer.every!(io, 1_000, |n, c| {
	c.write!(|m| { ..m, clock: n })
	Ok({})
})
```

`Dvui.every` stays for pure ticks. Docs should say when to use which:
- `every` for a write per tick;
- `Timer.every!` for work per tick (sampling, polling);
- `Timer.debounce!`/`on_input_latest` for debounce;
- `ctx.after!`/`ctx.debounce!` only for web code.

**Throttle** (at most one run per `ms`, the first wins) is a 6-line `when!`/`now!` loop; add it to the
cookbook, not the API.

**Subscriptions we lack**, all small view nodes (P3):
- `on_window_focus(Bool, s -> s)` (pause polling when hidden: battery);
- `on_appearance(|dark, s| ..)`;
- `on_file_drop` (area B owns the widget, we own the grant);
- a SIGTERM/`on_quit` hook (R17 already cancels everything and runs defers; an `on_close` exists for the
  window).

**Cost.** `Timer` is pure Roc plus kind 18 (an hour in `tasks.zig`). **Compatibility.** Desktop module;
web unaffected. **Risk.** None. **Recommendation: do now, P2** (it is cheap and removes a cookbook
footgun).

---

## 7. Error messages and debuggability

### 7.1 Problems (from our code)

1. **Task failures go to stderr only** (R12, kind 14: `task failed [path]: <Str.inspect(err)>`). A desktop
   app started from a launcher has no visible stderr, so an `Err(HttpErr(Network(..)))` in a `task` node is
   invisible to the user and to a bug report. `load` writes `Failed(e)`, but `task`/`task_of` have no
   equivalent.
2. **Task paths are often empty or opaque.** `Dvui.load` and `task_of` have no name, so the paths in
   `tests/desktop/sched/search.expected` are `[r]`, `[ro]` (the key only) and `expect tasks " "` (empty
   name). A real app with 5 loads cannot tell its failures apart.
3. **A crash in a handler, a hole or a defer is fatal** (R14), with one stderr line and no crash file.
4. **Debug facilities are split across env vars** (`BOINK_CHECK`, `BOINK_TRACE`) and a build option
   (`-Ddesktop-check`). The "broken promise" checks run only in a check build *and* only on the code path
   that ran.
5. **The busy detector cannot stop pure Roc** with no host calls (phase 11 notes), so a `while True {}` in a
   task freezes the app with no message.

### 7.2 Rivals

- roc-gui: specs report failures "in the words the specification used", and a missed locator lists the
  nearest texts (1.2).
- roc-gui: `.rgstats` SQLite captures with "recorder health" and an analyzer (`docs/observatory.adoc`).
- roc-gui: `troubleshooting.adoc` has a page per common failure (unknown argument, missing `libhost.a`,
  nightly mismatch).
- roc-gui: `Sqlite.detail : SqliteErr -> Str` turns typed errors into text for display.
- Terrocotta: nothing beyond Roc's own errors.

### 7.3 Proposals

- **`Dvui.task_or`** (checked, `stubs/packages/dvui/Dvui.roc`):
  ```roc
  ## `task`, but an error other than `Canceled` is written into the model by `on_err` (and not printed).
  task_or : Str, (Io(s) => Try({}, [Canceled, ..e])), ([Canceled, ..e], s -> s) -> View(s)
  ```
  The handler type includes `Canceled` (a row variable cannot exclude it); the wrapper never passes it.
  Also add `task_of_or` and the `on_click_run` family's `_or` forms only if apps ask. **Do now, P2** (about
  15 lines each).
- **Name everything.** Give `load` and `task_of` an optional name through a `Dvui.named(Str, View(s))`
  wrapper, or default the name to the nearest `Dvui.id`. The host knows the node, so this is a host-only
  change: the task path becomes `query-hits [roc]`. **P2**, hours.
- **A log file.** Every stderr line of the host (task failures, crashes, watchdog, busy) also goes to
  `$XDG_STATE_HOME/<app>/log` (rotated at 1 MiB). On a fatal crash, write `crash-<time>.txt` with the
  message, the last 50 dispatched events and the task tree. **P2**, about 1 day; it is the difference
  between "it closed" and a bug report.
- **Flags instead of env vars** (with T1): `--boink-check` (the law and debug checks at runtime; still
  compiled in the check build), `--boink-trace=FILE.json` in Chrome trace event format (each task a track,
  waits as spans). Perfetto then shows a task tree's timing; our trace lines already have every event.
  **P2**, about 1 day.
- **The dev overlay** of phase 17 (task counts and errors): add the last 5 task errors with their paths,
  clickable to copy. **With phase 17.**
- **Pure-loop stop.** A SIGALRM preemption check is described in the phase 11 notes ("would work but is not
  done"). Do it only in the check build: after 5 s without a host call, print the task path and abort the
  task as a crash (R14). **Later, P3.**
- **A troubleshooting page** with: the unknown flag; `failed to start filesystem watching` with `roc run`
  (build then exec; in our own MEMORY); the pin mismatch warning; `-j1` for compiler crashes; the
  broken-promise lines and what each means. **With docs.**
- **Compile-time messages.** The long `Attr(s)` type errors are area B (phantom widget types). From area C
  only: the `Try({}, [Canceled])` annotation errors new users hit when a task uses `?` on a different error
  (the stub `notes!` produced one: `It has the type: Try({}, [NotesErr(..)]) But the annotation says:
  Try({}, [Canceled])`). The docs should teach `Try({}, _)` for task annotations, or the open
  `[Canceled, ..]`, which the compiler warns is "redundant". **Docs, now.**

---

## 8. Docs and examples structure

**State.**
- `README.md` is web-first.
- The desktop guide (`docs/DESKTOP.md`) is planned for phase 17.
- The patterns table (DESIGN 5.4) is the best user material we have, and it is buried in a design doc.
- Every desktop example copies `arg_or` (8 copies).
- Tests live far from the apps (`tests/desktop/{scripts,sched,real}/<app>.txt`).

**Rivals.**
- roc-gui has a full manual (`docs/*.adoc`: getting started, platform API, resource access, testing,
  specifications, troubleshooting). Each example has `specs/` and a GIF.
- roc-gui's release publishes "an archive of the examples with their headers already pointing at that
  platform, so they build without a checkout" (`getting-started.adoc`).
- Terrocotta has an in-app **tutorial** example (`examples/tutorial/`, pages per widget). Each release has
  a notes file from `docs/release/TEMPLATE.md`.

**Proposals.**
1. **A `docs/DESKTOP.md` outline in this order** (phase 17; P1 for the outline):
   1. A counter.
   2. A form.
   3. Task nodes ("work that follows the model").
   4. `on_*_run` ("work a user starts").
   5. Combinators.
   6. Sockets.
   7. Tool mode.
   8. Testing (T1).
   9. Resources.
   10. The rules R1–R18 as an appendix.

   The 5.4 patterns become a cookbook page, with each pattern linking its example.
2. **An `Args` module in core** (checked, `stubs/packages/core/Args.roc`, 4 expects pass). It replaces
   the 8 `arg_or` copies, and web apps can use it too:
   ```roc
   Args :: [].{
   	list : Str -> List(Str)
   	first_or : Str, Str -> Str
   	flag : Str, Str -> Try(Str, [Missing])      ## --name=value or --name value
   }
   ```
   **Do now, P2** (trivial). The report's #5 also lists it; area B may claim it too, which is fine.
3. **Co-locate tests:** `examples/desktop/search.roc` + `search.test.txt` (T1).
4. **One "gallery" app** that shows each widget and each subscription. Terrocotta's tutorial shows the
   value. The widgets themselves are area B; the example is shared.
5. **A header comment in every example** saying which pattern it demonstrates (most have one; make it
   uniform).
6. **A release examples archive** (section 9).

---

## 9. Release, packaging and maturity

**State.**
- Web has `scripts/release.sh` (three bundles plus a check platform).
- Desktop path B (a prebuilt `libhost.a`, `targets/x64glibc/`) is phase 17.
- The binary is 35 MB with debug info (9.2).
- Fonts and images load from runtime paths.
- **There is no CI at all** (no `.github/`).
- The compiler pin moves by hand.

**Rivals.**
- roc-gui has 8 workflows: `ci`, `host`, `native`, `nightly` (daily compatibility with the newest nightly
  on three OSes, which files an issue), `release`, and more. It also has `SECURITY.md`,
  `THIRD_PARTY_LICENSES.md` and an `sbom/` directory. Shader tools are pinned by hash.
- Terrocotta CI runs `scripts/check.sh` (checks that `.roc-version` matches, `roc fmt --check`, `roc check`
  of each entry point) and `scripts/test.sh` on Ubuntu, macOS and Windows. The release workflow "validates
  the API version bump" against the previous release (`CONTRIBUTING.md`: `bump_check` `require`/`warn`).
- Terrocotta's `run_roc_check` treats exit 2 as success only when Roc printed "0 errors": the same quirk
  our `roc-build-app.sh` handles.

**Proposals (all P2 unless marked).**
1. **Phase 17 path B, plus:**
   - strip release binaries;
   - `scripts/package-desktop.sh app.roc`: a tarball with the binary, a `.desktop` file, an icon and
     `THIRD_PARTY_LICENSES` (DVUI, SDL3, FreeType, tls-records, the Roc builtins);
   - an AppImage later.
   About 2 days.
2. **Embedded assets** (5.2 item 7): `Dvui.font_bytes`/`image_bytes` taking `List(U8)` from Roc's
   `import "file" as x : List(U8)`, so a release does not depend on the working directory. Shared with
   area B (the attrs). About 1 day.
3. **A release examples archive**, as roc-gui does: `examples/desktop` with headers rewritten to the
   release URLs. Hours, in `release.sh`.
4. **A local CI script now, real CI later.** `scripts/ci.sh`:
   - `roc fmt --check`;
   - a pin check (every header equals `.roc-version`);
   - `check.sh`;
   - `zig build test e2e-web desktop-test-*`, capped, one job at a time.

   Plus `scripts/nightly-compat.sh` (section 4). GitHub Actions can call the same scripts later. P1 for
   the pin check (the f25da45 test showed every header carries its own pin, which is easy to miss).
5. **API stability check** (Terrocotta's bump check): a script that runs `roc check` of the *previous
   release's* examples against the new packages. A failure means a breaking change and needs a version
   bump plus a CHANGELOG line. Later, P3.
6. **`--boink-help` and `--boink-version`** (T1): print the platform version, the Roc nightly it was built
   with, and the DVUI commit. Part of T1.

---

## 10. Other small items found in the rivals

| Item | Rival source | Proposal | Rec. |
|---|---|---|---|
| `on_open` (an action after the first frame, before input) | roc-gui `Program.roc` `Config.on_open` | ours: `init!` gets a `Ctx` and can `ctx.run!`; a `task` node at the root does the same. Document it as the "first screen loads" pattern; no API | docs |
| HTTP limits with defaults (`max_response_bytes ?? 1 MiB`, `max_redirects ?? 3`) | roc-gui `Http.roc` `Config` | add `max_bytes ?: U64` to `Http` (host refuses with `HttpErr(TooLarge)`); today a large body is read whole | P3, hours |
| "A task that resolves to another task requires another `await-task`": explicit completion counting | roc-gui specifications | covered by `expect counters` (T1) | with T1 |
| Recents list kept by the platform | roc-gui `Access.recent!`, `remember_file!` | `File.data_dir!` + app code is enough for now | no |
| Deterministic frame capture for docs (`io.capture().start!`, `--capture`) | Terrocotta `examples/ide/App.roc:85-86`, roc-ray | `screenshot NAME` in window scripts (T1) produces doc images too | with phase 14/16 |
| Typed theme/appearance change wait | roc-gui `Appearance.next_change!` | `on_appearance` node (6.3) | P3 |
| Benchmarks with captures | roc-gui `benchmarks.adoc`, Terrocotta `bench/` | we have `scripts/bench.sh` (web); add `expect calls` budgets per example script as regression guards (cheap, T1) | with T1 |
| `SECURITY.md` | roc-gui | one paragraph: TLS (tls-records), CA bundle, `BOINK_CA_FILE`, no ambient file access yet | P3 |

---

## 11. Cross-cutting notes for areas A and B

- **A:** `on_*_run`'s `pending` is a full write. If area A's equality-gated `each` refresh lands, `pending`
  needs no write-mode variant. Do not add `on_click_run_shape`.
- **A:** T1's `expect calls` and `expect counters` are where area A's "plain handlers are cheap" promise
  gets enforced per example.
- **B:** `task_or`, `on_click_run` and the subscriptions take `Attr(s)`. If B's phantom widget parameter
  lands, they become `Attr(s, [Button])` and `Attr(s, [TextInput])`. Same shape.
- **B:** `font_bytes`, `image_bytes`, `on_file_drop` and the gallery example are B's widgets with C's
  packaging and grant needs.
- **B:** a role/label locator (roc-gui's `(role button :name ..)`) needs semantic labels on widgets.
  T1's `click text "..."` covers the common case without it.

---

## 12. Ranked list

Priority: P0 now and first; P1 now; P2 next (after phase 14/15); P3 later. "No" means reject.

| Rank | Item | Section | Cost | Web impact | Risk | Recommendation |
|---|---|---|---|---|---|---|
| 1 | Pin Roc to nightly f25da45: tested, every check/test/build passes; bugs 1–4 and the web `tasks.roc` speed crash are absent | 4 | 1 h + full test matrix | web moves to f25da45 too (fixes bug 3 there) | host runtime not yet run with f25da45 | **P0, do now** (own commit, after phase 14, gated on `zig build` matrix) |
| 2 | T1: one `--boink-test` runner: seeds in the binary, JSON report, exit codes, `--boink-*` flag namespace, `expect model/requests/counters`, `click text`, exactly-one-match rule, miss diagnostics, real-mode `route` intercept, inline-`expect` failures | 1.3, 1.6 | 2–3 d | none | low; touches files phase 14 edits now | **P1, right after phase 14** |
| 3 | `on_click_run`, `on_click_latest`, `on_submit_run`, `on_input_latest` in `Dvui`; tasks-first docs order; `signup.roc` off `ctx.post!`; drop unused `_ctx` handlers | 2 | 0.5 d | none now; `Html` gets them in phase 18 (not before: they would crash) | none | **P1, do now** |
| 4 | Pin check + `scripts/ci.sh` + `scripts/nightly-compat.sh` (roc-gui's daily nightly job, local) | 4, 9 | 0.5 d | covers web too | none | **P1** |
| 5 | Errors users can see: `Dvui.task_or`, named task paths (default to `Dvui.id`), log file + crash file, `--boink-trace=json` (Perfetto) | 7 | 2–3 d | `task_or` is core-shaped; web later | low | **P2** |
| 6 | Files: read/write (atomic)/list/watch/pickers/data dir; `Desktop.open!/notify!/env!` | 5 | 3–4 d | none (desktop modules) | chooser portability | **P2** |
| 7 | `Timer.every!` (drift-free, skip late ticks), `Timer.debounce!`, monotonic kind 18 | 6 | 2 h | none | none | **P2** |
| 8 | `Args` module (replaces 8 `arg_or` copies) | 8 | 1 h | usable by web apps | none | **P2** (do with any example touch) |
| 9 | Release: path B + strip + `package-desktop.sh` + licenses + embedded fonts/images + examples archive | 9 | 3–4 d | none | low | **P2, with phase 17** |
| 10 | `docs/DESKTOP.md` outline, cookbook from 5.4, troubleshooting page, `Try({}, _)` task annotation advice | 7, 8 | 1–2 d | none | none | **P2** (outline P1) |
| 11 | Monkey mode (`--boink-monkey SEED STEPS`, law + checks per step) | 1.6 | 1 d after T1 | none | none | **P2** |
| 12 | T3: typed Roc tests (`pf.Sim`) run by the simulation host | 1.5 | 3 d | none | medium | **P3, later** |
| 13 | `Io.restrict` (capability attenuation by kind group, pure Roc) | 3 | 0.5 d | works on web unchanged | none | **P3, later** (when packages appear) |
| 14 | Process `run!` (cancel kills), then `spawn!` owned by the scope | 5 | 1–2 d | none | low | **P3** |
| 15 | Clipboard text API; notifications; appearance and window-focus subscriptions; `on_quit` | 5, 6 | 1–2 d | none | low | **P3** |
| 16 | HTTP `max_bytes`; SIGALRM pure-loop stop in check builds; API bump check; `SECURITY.md` | 7, 9, 10 | 1–2 d | some apply to web | low | **P3** |
| 17 | File-system grants as handles (`Grant.Dir`), next to the path API | 3 | 2 d | n/a | low | **Decide with item 6; later** |
| 18 | Retire curried `Ctx` reply effects | 2 | — | breaks 11 web examples; the block platform has nothing else | — | **No** (keep for web; desktop docs drop them) |
| 19 | A pure-Roc `Io.scripted` that applies writes | 1.4 | — | — | impossible: tasks are `=>`, `expect` is pure, no mutable cell | **No** (document the limit; use T1/T3) |
| 20 | roc-gui-style `Access` in `init!`; Terrocotta-style permission manifest | 3 | large / small | changes the app contract shared with web / none | — | **No, for now** |
| 21 | SQLite, audio, HID, system monitor, PTY | 5 | large | — | — | **No** (not for the first desktop release) |
