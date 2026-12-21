# Boink (desktop plan) vs Terrocotta vs roc-gui: app code, reactivity, risk

Date: 2026-11-19. Revised 2026-11-26: section R, and the rows marked "revised 2026-11-26" in sections 6, 8, 10 and 11. This is a local report. It is not a design decision.

Note (2026-11-24, WRITES W6): the write modes and lifts named below as of 2026-11-19 are gone from `Html`: the `on_at` family (`on_input_at`, `on_click_at`) and `.quiet()` (now `.writes("path")`, a `scope("path", ...)`, or `[].f` for an item field), `focus_keyed` (`scope("path", focus(lens, v))`), `focus_shared`/`focus_with` (`scope("l|shared", focus(local.with_shared(sh), v))`) and `each_shared` (`scope("xs|shared", each_with(lens, key, Lens.shared({}), item))`); see `CHANGELOG.md`. The frozen `Dvui` package keeps its own forms. The text below is left as written.

## R. Revision of 2026-11-26

What changed on the Boink side since 2026-11-19. The Terrocotta and roc-gui columns are not read again: they describe `d497a06` and `1281c0f`. The Boink comparison with roc-gui and Terrocotta is kept current in `docs/BOINK_COMPARISONS.md` (sections "Terrocotta" and "roc-gui").

| Section | 2026-11-19 | 2026-11-26 |
|---|---|---|
| 0, 9: status | Desktop designed; no window, no real HTTP or sockets; `Task.all!`, `race!`, `timeout!`, `scope!` fatal stubs | The DVUI platform runs: window, tasks with these combinators, HTTP(S), stdio, WebSockets (`docs/dvui/README.md`). It is frozen since 2026-11-21. The Blitz desktop host (Stylo CSS, Taffy, Vello) replaces it and is in development. DVUI apps may use `.boink` templates since 2026-11-26 |
| 1, 6: reactivity | Write tracking by scope, plus write modes (`on_*_at`, `on_*_shape`, `.quiet()`, `on_click_list`) and gates | Precompiled hole tracking (`README.md`, "Precompiled hole tracking"): each hole has a static read set and each handler a static write set of model paths (labels). Templates get exact labels from `boink`. L3 states them with `Html.scope` and `.writes`, read by `boink check` (L1, L2) and checked by the check host. W6 removed the write modes; C3 removed the gates (`each_eq`, `focus_eq`, `memo`). Edit reports (`on_edit`) make list edits exact. `computed`: the engine part (K1, `5eec6e2`) is built; the constructors `View.computed` and `Html.computed` (K2) are pending. Write sets from the `if` arms that ran are designed (`docs/BOINK_RUN_WRITES.md`) |
| 2, 4: effects | Tasks get `Io(s)` and write with `io.write!(f)`; a task at the root writes "all" | Still built that way. Decided design, not built (`docs/BOINK_TASK_WRITES.md`, user decisions 2026-11-26): a task gets `io : Io({})` for effects and one opaque `Writer(T)` per place it writes (`write!`, `defer!`, `read!`, `when!`). In a template, `ctx.at(p1, p2, ...)` makes each writer's lens and labels from one path list, so each write has its own write set and needs no promise. There is no `Io(T)` task form. A task node is `<boink:effect key= on=>`; promises get `{#await}` |
| 3: type safety | An attribute on the wrong widget compiles | Templates check elements and attributes against a schema per target; typed values go through Roc encoders, so a wrong value is a `roc check` error at the `.boink` line (A+, `docs/TEMPLATE_TARGETS.md` 2). The L3 `Dvui` package is unchanged (frozen) |
| 5: testing | `TestHost` and the internal script language; `Io.scripted` drops writes | `.scm` specs (the roc-signals format, also S-expressions as roc-gui's) adopted as the one UI test format: a native runner on `TestHost` with effect steps (`stub-http`, `run-effect`, timers, ports), and a web runner on `roc-playwright` (SP0 to SP2c built). Desktop and DVUI runners: SP3, open |
| 8: concepts | About 20 | About 9 for a template app and 11 for an L3 app (`docs/BOINK_COMPARISONS.md` 2.4.4). Many of the 20 forms are gone |
| 10: fixes | Proposed | Fix 1: resolved another way (labels in place of write modes). Fix 2: done for templates (schema, A+). Fix 3: answered by `.scm` specs. Fix 4: designed (task writers, async handlers X2b), not built. Fix 5: DVUI frozen; on Blitz, widgets are HTML elements with CSS [inferred]. Fix 6.1: the compiler is pinned to `nightly-2026-11-15-f25da45` (`perf/sizes.tsv` header) |

## 0. What was compared

| | Boink (ours) | Terrocotta | roc-gui |
|---|---|---|---|
| Repo, commit | this worktree, branch `gpu-platform` (design through phase 10) | **https://github.com/obust/terrocotta** at `d497a06` (0.3.0, 2026-11-18). The user wrote "terrocotta", and that is the real repo name, not "terracotta". Description: "Clay meets Roc". It is a Roc package that builds native UI apps on the `roc-ray` platform (raylib) | https://github.com/lukewilliamboswell/roc-gui at `1281c0f` (0.1.0, 2026-11-11). A Roc platform with a Rust host on GPUI |
| Compiler | Zig compiler, `nightly-2026-11-18-a520eed` | Zig compiler, pinned to `nightly-2026-11-15-f25da45` (`.roc-version`) | Zig compiler. CI takes the latest nightly; scripts pin `nightly-2026-11-10-f7d1f19` (`Blueprint.roc`) |
| Architecture | The view is a value built once. Holes read the model and handlers are continuations `s -> s`. A retained tree is patched by holes and walked into DVUI. Effects are structured tasks `Io(s)` | Elm MVU (`Msg`, `update!`, `view`) in immediate mode. Each frame re-runs `view`, rebuilds the Clay layout and draws with raylib | No `Msg`. Handlers return an `Action(state)`. `render : state -> Elem(state)` re-runs per component boundary. Components are get/set "translate" boundaries |
| Activity | 22 commits (Oct–Nov 2026) | 422 commits (Jul–Nov 2026), almost all by one author; tags 0.1–0.3; CI on 3 OSes | ~700 commits (Sep–Nov 2026), one author, much of it agent-assisted; tags 0.1.0-rc1 and 0.1.0 |
| Platforms | Web today (HTML block platform). Desktop is designed; the engine and scheduler run in the test hosts, but there is no real window yet (phase 14) | Desktop: Linux, macOS, Windows (via roc-ray). No web | Desktop: Linux Wayland and macOS (Windows per the README; `overview.adoc` lists only the first two). No web |

How I read them. I cloned both repos into `.tmp/compare/{terrocotta,roc-gui}/repo` and only read the code; I built and ran nothing. Their code below is quoted from those clones unless marked **(sketch)**. A sketch is my faithful equivalent written in their API and is not type-checked. I did no benchmarks, as the brief asked.

**Our status matters for a fair verdict.** The desktop design (DESIGN.md sections 4–5) is mostly specified, and parts of it already run:
- Running now: TestHost, the engine law, task nodes, ownership, keys, `when!`, `defer!` and simulated HTTP.
- Fatal stubs today (phase 10 notes): `Task.all!`, `race!`, `timeout!` and `scope!`.
- Not built yet: real HTTP (phase 12), WebSockets (13) and the window loop (14).

Terrocotta and roc-gui both ship working apps. Every desktop example of ours below type-checks (phase 4), but most cannot yet run end to end.

---

## 1. Programming model

| | Ours | Terrocotta | roc-gui |
|---|---|---|---|
| State | One `Model`. The view is `View(Model)`, built **once** | `AppModel`, wrapped by the app as `Model : Program.State(AppModel, Msg)` (runtime state: layout, focus, hover, scroll) | One `State`. `render : State -> Elem(State)` |
| Event to state | Continuation: `on_click(\|m\| { ..m, count: m.count + 1 })` | `Msg` tag, then `update! : AppModel, Msg, App.Io, App.Input(Msg) => AppModel` | Continuation returning an action: `on_press: \|s, _\| Gui.Action.update({ ..s, clicks: s.clicks + 1 })` |
| Purity of handlers | Pure `s -> s`. Effects only through `on_*_with(\|m, ctx\| ...)` | `update!` is effectful (`=>`) and may do file and clipboard IO inline | Handlers are effectful (`=>`). `system-monitor` starts timers and samplers synchronously in a handler |
| Components | A `View(a)` lifted by a lens: `focus(lens, v)`, `each(lens, key, v)`, `each_sel`, `scope(path, v)` (was `focus_keyed` until W6) | Nested `Msg` plus `Element.map` (walks the child tree every frame). Index-addressed list children | `Gui.translate(render, get, set)`, `translate_with` (key, memo), `try_translate` (removable), `keyed_col` over `KeyedSeq` |
| Child to parent | The child writes the part it is given. Parent policy is a lens (e.g. `with_shared`) | The parent pattern-matches the child's `Msg` (the `Delete` hack below) or gets an `{ model, action }` return | `Action.delegate(s)` with `on_delegate` in the parent |
| Shared state | `shared` field + composables (`Auth.In(q, r)`) + `focus(local.with_shared(sh), v)` / `each_with(..., Lens.shared({}), item)` under a pair `scope("l|shared", ...)` (were `focus_shared` / `each_shared` until W6). Nobody passes it down | Pass it down by hand | Pass it down by hand, or widen the `get`/`set` |

Ours and roc-gui share the core idea: no `Msg`, handlers are functions of the state, and composition is by lens. They differ in where the costs land:

- **Ours: lenses use `over`, roc-gui uses `get`/`set`.** Our lenses write in place. Our measurements (signals doc 4.8) show a get/set lens costs 1.79 s against 0.00 s for `over` in the 100k-list case. roc-gui's own `Action.roc:6-14` warns about the same copying when a handler captures the render-time state.
- **Ours: views are built once, roc-gui re-renders a boundary.** In ours, a lifted subtree costs nothing per event. In roc-gui, `render` of the boundary re-runs.
- **roc-gui has a child-to-parent channel we lack.** `delegate`/`on_delegate` lets a child propose a state and the parent accept, rewrite or reject it (`review-queue`). Ours has no equivalent; a child can only write what its lens reaches.

Terrocotta is classic MVU, with all its boilerplate. Its own todos example shows the classic pain, quoted from `examples/todos.roc:124-135`:

```roc
TodoMessage(index, todo_msg) =>
	match todo_msg {
		Delete => { ..model, todos: model.todos.drop_at(index) }   # parent intercepts the child's Msg
		Toggle =>
			match model.todos.get(index) {
				Ok(todo) => {
					todo_updated = Todo.update(todo, todo_msg)       # child's own update has `Delete => model`
					{ ..model, todos: model.todos.set(index, todo_updated).ok_or(model.todos) }
				}
				Err(_) => model
			}
	}
```

In ours the same feature is `Dvui.on_click_remove({})` in the item and `on_toggle(|b, t| { ..t, done: b })`. The item never knows its index.

---

## 2. The same apps side by side

### 2.1 Counter

**Ours** (`examples/desktop/counter.roc`, view part):

```roc
Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	window([Dvui.title("Counter"), Dvui.size(320, 200)], [
		row([Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)], [
			button([Dvui.id("dec"), on_click(|m| { count: m.count - 1 })], [text("-")]),
			label([Dvui.font_size(24), Dvui.weight(Bold)], [text_of(|m| m.count.to_str())]),
			button([Dvui.id("inc"), on_click(|m| { count: m.count + 1 })], [text("+")]),
		]),
	])
```

**Terrocotta** (`examples/counter_l3/app.roc`, condensed only by joining lines):

```roc
Model : Program.State(AppModel, Msg)
AppModel : { count : I32 }
Msg : [Decrement, Increment]

configure : List(Str) -> App.Config
configure = |_args| App.default.with_title("Counter Example").with_size({ width: 320, height: 210 })

init! : App.InitCallback(AppModel, [])
init! = |_io| Ok({ count: 0 })

update! : AppModel, Msg, App.Io, App.Input(Msg) => AppModel
update! = |model, msg, _io, _input| match msg {
	Decrement => { ..model, count: model.count - 1 }
	Increment => { ..model, count: model.count + 1 }
}

view : AppModel -> View(Msg)
view = |model| box({ style: |_| style.direction(Col).background(theme.palette.surface.base.fill) },
	[box({ style: |_| style.height(Fit({})).gap(theme.gap).direction(Row) }, [
		button(theme, Primary, False, "-", [OnClick(Decrement)]),
		text("Count: ${model.count.to_str()}"),
		button(theme, Primary, False, "+", [OnClick(Increment)]),
	])])

program = Program.new(configure, init!, update!, view)
```

Terrocotta's README shows a shorter `update! : AppModel, Msg => AppModel`, but that form is out of date: the repo's code uses the four-argument form above.

**roc-gui** (from `docs/releases/0.1.0-rc1.adoc:17-33`; the repo's `examples/counter_l3` is a 170-line styled two-card version of it):

```roc
app [State, main] { pf: platform "{package-url}" }
import pf.Gui
State : { clicks : U64 }
render : State -> Gui.Elem(State)
render = |state| Gui.col({ label: "Counter", gap: 8, padding: 12 }, [
	Gui.text("Clicked ${state.clicks.to_str()} times"),
	Gui.button({ caption: "Click me", label: "Click me", on_press: |s, _| Gui.Action.update({ clicks: s.clicks + 1 }) }),
])
main : Gui.Program(State)
main = Gui.run({ init: |_access| { clicks: 0 }, render })
```

**Verdict.** Ours and roc-gui are equally short. Terrocotta needs about twice the declarations: a `Msg` type, a four-argument `update!`, `configure` and `Program.new`.

- **What a click recomputes.** In ours, a click calls one hole. roc-gui re-renders the boundary; its spec asserts `:rendered 1`. Terrocotta re-runs `view`, the layout and the event bindings every frame, clicked or not.

### 2.2 Todo list

**Ours** (`examples/desktop/todos.roc`, the essential parts):

```roc
Todo : { id : Str, title : Str, done : Bool }
Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool }

item : View(Todo)
item = Dvui.row([Dvui.class("todo"), Dvui.gap(8), Dvui.hover(Dvui.bg(Token("primary")))], [
	Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
	Dvui.label([Dvui.width(Fill)], [Dvui.text_of(|t| t.title)]),
	Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
])

# in view:
Dvui.text_input([Dvui.value_of(|m| m.draft),
	Dvui.on_input_at(draft_lens, |v, _| v),          # quiet write: list items are not refreshed
	Dvui.on_submit_shape(|_, m| add(m))]),            # shape write: kept items are not refreshed
Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.each(todos_lens, |t| t.id, item)]),   # culled

todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })
```

**Terrocotta** (`examples/todos.roc`). It has two component namespaces, `Todo := {}.{ Message, Model, update, view }` and `TodoForm`, plus these parts:

```roc
Msg : [TodoMessage(U64, Todo.Message), FormMessage(TodoForm.Message), AddTodo(Str)]
# update!: the 15-line TodoMessage block quoted in section 1, plus
FormMessage(form_msg) => { ..model, form: TodoForm.update(model.form, form_msg) }
# view:
TodoForm.view(model.form, model.font) |> map(|msg| FormMessage(msg)),
Widget.button(theme, Primary, False, "Add", [OnClick(AddTodo(model.form.value))]),
model.todos.map_with_index(|todo, index| Todo.view(todo) |> map(|msg| TodoMessage(index, msg))),
```

The text cursor is app state, `TodoForm.Model : { value : Str, cursor : U64 }`. The app also stores the font handle in the model.

**roc-gui** **(sketch)**. roc-gui has no todo example, and none of its examples call `keyed_col`. This sketch uses its real props (`TextInputProps`, `CheckboxProps`, `ButtonProps`) in the flat style its examples use:

```roc
State : { todos : List({ id : U64, title : Str, done : Bool }), draft : Str, next_id : U64 }

row = |t| Gui.row({ gap: 8 }, [
	Gui.checkbox({ label: t.title, checked: t.done,
		on_change: |s, e| Gui.Action.update({ ..s, todos: s.todos.map(|x| if x.id == t.id { ..x, done: e.checked } else x) }) }),
	Gui.button({ caption: "x", label: "Remove ${t.title}",
		on_press: |s, _| Gui.Action.update({ ..s, todos: s.todos.drop_if(|x| x.id == t.id) }) }),
])

render = |state| Gui.col({ label: "Todos", gap: 8, padding: 16 }, [
	Gui.text_input({ label: "New todo", value: state.draft,
		on_change: |s, e| Gui.Action.update({ ..s, draft: e.value }),
		on_submit: |s, _| Gui.Action.update(add(s)) }),
	Gui.col({ gap: 4 }, state.todos.map(row)),
])
```

Without `translate_with`/`keyed_col` per row, roc-gui re-renders every row on each key press, and per `architecture.adoc` they get fresh node ids. Keyed boundaries fix that, at the cost of a `get`/`set` per row and an opt-in `memo` comparator.

**Verdict on the todo list.**
- **Ours is the shortest and needs no ids or indexes in handlers.** The price is two hand-written lenses and two "write mode" choices (`on_input_at`, `on_submit_shape`) that are optimisations the author must know about (section 6).
- **Terrocotta needs the most code**, and it is index-based.
- **roc-gui is short but O(n) per keystroke** unless the author adds keyed boundaries.

### 2.3 A form that posts

**Ours** (`examples/desktop/signup.roc`):

```roc
Dvui.button([Dvui.disabled_of(|m| !valid(m)), Dvui.on_click_with(submit!)], [Dvui.text("Sign up")]),

submit! : Model, Ctx(Model) => Model
submit! = |m, ctx| {
	ctx.post!("${m.api}/signup", body.to_utf8(), |r| |s| match r {
		Ok(resp) => { ..s, status: "sent: ${resp.status.to_str()}" }
		Err(_) => { ..s, status: "network error" }
	})
	{ ..m, status: "sending" }
}
```

**roc-gui** (the shape of `http-workbench/Workbench.roc:143-203`, trimmed):

```roc
send_method = |state, method| {
	id = state.next_id
	Gui.Action.task({
		pending: { ..state, next_id: id + 1, active_id: id, sending: True },
		run: || {
			client = state.access.http!()?
			client.send!({ timeout_ms: 2_000, max_response_bytes: 262_144 }, request)
		},
		resolve: |latest, result| if latest.active_id != id Gui.Action.none() else match result {
			Ok(response) => Gui.Action.update({ ..latest, response: ..., sending: False })
			Err(error) => ...
		},
	})
}
```

**Terrocotta** has no HTTP. Its async pattern is `Task.spawn_with!(input, || FileLoaded(id, workspace.read_text!(path)), map_msg)` inside `update!`, followed by a `FileLoaded` branch that checks by hand whether the result is still wanted (`ide/ui/Editor.roc:101-112, 240-262`).

**Comparison.**
- **The shapes are close.** Our `ctx.post!(url, body, |r| |s| ...)` reply corresponds to roc-gui's `resolve: |latest, result| ...`. Both apply the reply to the latest state.
- **roc-gui's `{ pending, run, resolve }` record reads a little better** than our curried `|r| |s|` reply.
- **Our stale-result answer is better.** roc-gui suppresses stale results with an `active_id`/`generation` field in nearly every example. In ours, a task's writes are dropped once its owner or key is gone (R6, R7), so `checks.roc` and `search.roc` need no request ids.

### 2.4 Concurrent, cancellable, long-running work

**Ours: debounced search** (`examples/desktop/search.roc`). There is no request id and no timer handle:

```roc
search! : Str, Io(Model) => Try(List(Str), SearchErr)
search! = |q, io| {
	io.sleep!(250)?                                   # the debounce: a new query cancels this wait
	api = io.read!(|m| m.api)
	body = Http.get("${api}/?q=${q}").send!(io, Http.as_text)?            # aborted on cancel
	Ok(body.split_on("\n").drop_if(|l| l == ""))
}
# in view:
Dvui.load(|m| m.query, hits_lens, search!),           # Remote: Loading / Ready / Failed
```

**Ours: fan-out with a per-source timeout, then a total** (`dashboard.roc`):

```roc
counts = Task.all!(io, urls.map(|url| |c| panel!(c, url)))?
# panel!: Task.timeout!(io, 5_000, |c| Http.get(url).send!(c, Http.as_text)), then io.write! its own panel
Dvui.task_of(|m| m.round.to_str(), |_, io| load_all!(io)),   # "Reload" bumps round: the old load is canceled
```

**Ours: a socket for the life of a screen, with reconnect and a heartbeat scoped to one connection** (`chat.roc`):

```roc
Task.scope!(c, |s| {
	_beat = Task.spawn!(s, |h| heartbeat!(h, conn))     # canceled when this connection's scope ends
	pump!(s, conn, on_presence!)
})
```

**Ours: bounded concurrency in 5 lines** (`uploads.roc`):

```roc
slots! = |io| {
	while Bool.True {
		io.when!(|m| if (m.items.count_if(|it| it.status == Running) < 3 and m.items.any(|it| it.status == Queued)) Ok({}) else Err(Full))?
		io.write!(|m| { ..m, items: start_first(m.items) })
	}
}
```

**roc-gui: a periodic sampler** (`system-monitor/Monitor.roc:89-110`). Each tick is a new task that re-issues itself from `resolve`, with a hand-made generation guard:

```roc
wait_next = |state, session, generation| Gui.Action.task({
	pending: { ..state, run_state: Running(session), status: Live },
	run: || match session.timer.next!() {
		Canceled => Stopped
		Fired => match session.sampler.sample!() { Ok(s) => Sampled(s), Err(e) => SampleFailed(e) } },
	resolve: |latest, result| if latest.generation != generation Gui.Action.none() else match result {
		Sampled(snapshot) => ... wait_next({ ..latest, history: bounded }, session, generation)
		... },
})
```

Streams (a PTY in `terminal-workspace`, TCP, file watches) follow the same recursive-task pattern.

**What roc-gui gets right:**
- **Owner-scoped lifetimes.** Removing the owning boundary cancels its tasks and drops their completions.
- **`keyed_task` and `cancel`.** A new task with the same key replaces the old one.
- **Interruptible waits** for timers, watches and SQLite.

**What roc-gui lacks:**
- **No join or race.** It has no `all`, `race` or `timeout`; parallel requests are separate tasks whose results arrive as separate `resolve`s.
- **No direct-style sequencing.** Every step of a multi-step flow is another `resolve` hop.
- **HTTP cannot be aborted.** Its completion is only dropped.
- **No streaming HTTP.**

**Terrocotta has no subscriptions, timers or cancellation.** `architecture.md` says: "Terrocotta currently has no managed effect or subscription abstraction." Frame ticks come from an `OnInput` handler that fires every frame (`game-sunnyland/main.roc:80-99`).

**Verdict.** On paper, ours is clearly the best of the three: direct style, structured scopes, cancellation by data (`task_of`, `show`), `defer!` and `when!`. The upload, chat, ticker and checks apps would be two to four times longer in roc-gui's resolve-chain style and impossible in Terrocotta without writing a scheduler.

The caveat is that most of this is not running yet:
- `Task.all!`, `race!`, `timeout!` and `scope!` are fatal stubs (phase 11).
- Real HTTP and WebSockets are phases 12–13.

roc-gui's version runs today, across a dozen real apps.

---

## 3. Boilerplate, readability, type safety

| Concern | Ours | Terrocotta | roc-gui |
|---|---|---|---|
| Per-app ceremony | `app [Model, init!, view]`; `init! : Str, Ctx(Model) => Model`; an `arg_or` helper copied into 8 examples | `Model : Program.State(..)`, `configure`, a four-argument `update!`, `Program.new` | `Gui.run({ init, render, window })` |
| Per-field lens | `Lens.new(\|m\| m.todos, \|m, f\| { ..m, todos: f(m.todos) })` per list or field | n/a (`map` over `Msg`) | Inline `get`/`set` at each `translate` |
| Misspelled widget prop | `Dvui.colour(...)` is a compile error (functions). But **an attribute on the wrong widget compiles**: `on_slide` on a `button` or `checked_of` on a `label` silently does nothing, and `hover(radius(2))` is only a check line from the host (`props.zig` returns `.unknown`) | Closed nominal attribute record and a style builder: rejected by the compiler | Closed props record per widget (`ButtonProps`, `CheckboxProps`) with `??` defaults: rejected by the compiler |
| Event payloads | Typed in `Dvui` (`on_toggle : (Bool, s -> s)`, `on_slide : (F64, ..)`, `KeyEvent`). Stringly in web `Html.on("change", \|v, t\| v == "true")` and in `on_with(event, ..)`. A misspelled event name in `on_with` silently never fires | Typed (`OnPointer(Box(PointerEvent -> msg))`). Needs `Box.box` around callbacks | Typed (`Event.Check {checked}`, `TextChange {value}`) |
| Wrong state type in a child | Compile error (`View(Todo)` in a `View(Model)` without `each`/`focus`) | Compile error (`View(Msg)`) | Compile error (`Elem(child)` needs `translate`) |
| Theme tokens | `Token("primary_dark")` is a string; a missing token is unchecked | Typed palette roles | Typed colours (`0x9B4A32.Gui.Color`) |
| Test locators | CSS-like strings (`"row.field text_input"`) | n/a | Strings (`(role button :name "...")`); `label` doubles as the accessibility name |

**Readability.** Our apps read best when the domain is about time, because the async code reads top to bottom (`checks.roc`, `uploads.roc`, `chat.roc`). roc-gui's props records are explicit but verbose: its counter card spends about 15 fields on one button, and style fields are copied into every props type. Terrocotta's style builder (`style.width(Fit({})).pad(8, 8, 8, 8).background(...)`) is the nicest of the three for styling, and its hover-aware `style: |status| ...` is elegant.

**Error messages users will hit:**
- **Ours:**
  - Type errors in a deeply generic `View(s)` and `Attr(s)` when a handler's state type is wrong. These are long, because `Attr(s)` is an opaque union of function types.
  - Lens mistakes.
  - Runtime "broken promise" lines (check build only) for capture, quiet, shape, keys and focus_keyed mistakes. These are unusually specific and good (signals doc 4.7), but they appear only when the check host runs that code path.
- **roc-gui:** a `crash` on some invariants (e.g. `virtual_list` `row_height`); otherwise type errors.
- **Terrocotta:** mostly type errors on `Msg` mismatches, which are the most familiar to Elm users.

---

## 4. Effects in app code: summary

| | Ours | Terrocotta | roc-gui |
|---|---|---|---|
| HTTP | `Http.get(url).send!(io, Http.as_text)` (direct style); `ctx.get!` with a reply | none | `client.send!` in `run`, then `resolve` |
| Timers | `io.sleep!`, `every`, `ctx.after!`, `debounce!` | per-frame `OnInput` | `Timer.start!` handle, `next!` in a re-issued task |
| Subscriptions | View nodes with block lifetime (`every`, `on_key_down`, `shortcut`, `task`) | none | Recursive tasks |
| WebSocket | `pf.WebSocket` (roc-websocket), owned by a scope | none | TCP only (`Tcp.roc`), no WebSocket |
| Cancellation | By owner, key, data (`task_of`, `show`) or `cancel!`; aborts in-flight HTTP | none (manual staleness) | By owner boundary, `keyed_task`, `cancel`; HTTP not aborted |
| Parallel | `Task.all!`, `race!`, `timeout!` (designed; stubs today) | none | Several independent tasks |
| Structured lifetime | `Task.scope!`, `spawn!` children die with the scope, `defer!` | none | Boundary owns tasks |
| Capabilities | none: any handler or task may call any `Io` op | `configure` declares permissions (`Directory(.., ReadWrite)`, clipboard) | Unforgeable `Access` given to `init`, plus `--host-cap-*` flags |
| Other I/O | stdio | files, clipboard, audio, assets | files, watch, SQLite, process/PTY, clipboard, audio, HID, system monitor |

Both rivals have a capability model, which we lack. roc-gui's resource breadth is far ahead.

---

## 5. Testability without a host

**Ours:**
- **`TestHost` is pure and works in `expect`.** It mounts the view, fires events by selector, applies writes, lists the running task nodes and checks the render law (`lawful()`). For example, from `uploads.roc`:
  ```roc
  h1 = TestHost.start(view, m).write(|x| cancel_all(x))
  h0.tasks() == ["slots ", "upload ", "upload "] and h1.tasks() == ["slots "] and h1.lawful()
  ```
- **Task tests are limited.** Tasks are tested through `Io.scripted` in a `main!` app, not in `expect` (`roc test` cannot call effects). `Io.scripted` **drops writes**, so a test can check what a task returns but not what it did to the model.
- **The engine script language is internal only.** It has `click`, `type`, `expect text|calls|law|tasks` and a seeded simulation clock with HTTP routes (`tests/desktop/sched`), but it is not an app-facing tool.

**Terrocotta:**
- **Pure `update` functions are easy to `expect`**, and the IDE example has about 80 such tests. For example, `CommandPalette.update(Open(..), ChooseFile("index.html"))`.
- **Keymaps are testable through device fakes:** `Devices.none.with_key_pressed(KeyZ)`.
- **There is no UI-driving harness, and effectful `update!` paths are untested.**

**roc-gui:**
- **Every app binary has a headless semantic spec runner and a real-window runner.**
- **Specs are S-expressions** with fixture servers, deterministic samplers, `(await-task)`, accessibility locators and **work counters** (`(expect-component-work :rendered 1 :compared 0 ...)`).
- The `stale-response.scm` spec tests an async race end to end.
- **The weakness:** there is no unit-level `update` to call, and specs are untyped strings.

**Verdict:**
- **Ours is better than Terrocotta for UI logic.** We can drive the real view and check the law.
- **Ours is worse than roc-gui for async behaviour.** roc-gui users get a shipped, documented, deterministic async spec runner; ours exists only inside the repo's test infrastructure.

---

## 6. Reactivity guarantees

| | Work per event | Predictability | Pitfalls |
|---|---|---|---|
| Ours | Only the holes of the scopes a write can reach (signals doc 4.6): ancestors of the origin plus the origin's subtree; `each` siblings skipped. TodoMVC with 100 todos: typing 11 holes, an item toggle 16, a root write 412. No tree is rebuilt or diffed. Desktop: then one DVUI immediate-mode walk of the retained tree per frame (culled `scroll`/`each`) | High, and measurable (`TestHost.evals`, `expect calls`) | (1) **Write modes**: `on_input_at`, `on_click_at`, `on_*_shape`, `on_click_list`, `on_click_remove`, `on_select`. A wrong pick (a "quiet" handler that does change a list) leaves the UI stale in the release build; only the check host reports it. (2) **Model capture** in handlers/replies makes writes copy (perf only, reported in check mode). (3) **Lens laws**: the phase-7 finding that a filtered lens over an `each` must round-trip core's take/swap/put; a natural "put back by id" setter **loses the item** (`tests/desktop/apps/lists.roc` needs a 15-line positional setter). (4) `Io.focus` with an index lens writes the wrong row after a removal (R18). (5) Unkeyed sibling `focus` always refreshes; `each_shared` refreshes all items on any shared change |
| Terrocotta | Everything, every frame: `update!` for all messages, `layout.clear()`, `view(model)`, `Element.map` over child trees, a new event-binding `Dict`, `layout.solve`. Text measurement is cached | Simple: there is no incremental state to be wrong about, and cost is O(view) per frame whether or not anything changed | Burns CPU when idle (examples run `Uncapped` frame pacing); `Auto` element ids depend on sibling order (focus or scroll state can jump to another element when siblings change); events resolve against the previous frame's layout |
| roc-gui | The originating boundary's `render` re-runs; nodes outside retained (keyed, memoized) subtrees get fresh ids; no node diff | Good: the work is visible as spec counters | Flat apps (most examples) re-render everything per event; `memo` comparators are app-owned correctness contracts ("a false positive is an app bug"), our shape/quiet problem in another form |

**Verdict.** Ours gives the strongest guarantee (fine-grained, O(changed scope), no diff), and it is the only one of the three with a law checked after every event in tests.

- **Our worst pitfall is the write-mode vocabulary,** which leaks performance concerns into app code and fails silently in release.
  Revised 2026-11-26: the write modes are gone (W6). What is left: a wrong label in hand-written L3 (`Html.scope`, `.writes`) is a stale page in release; `boink check` reads it and the check host checks it. Templates have no such promise (section R).
- **roc-gui has the same class of issue in `memo`,** but there it is opt-in and rarer in practice.
- **Terrocotta avoids the problem entirely** by paying full cost every frame.

---

## 7. Styling, layout, widgets, reach

| | Ours (`Dvui`) | Terrocotta | roc-gui |
|---|---|---|---|
| Layout | row, column, flow (wrap), stack + anchor, grid(cols), scroll (virtualised `each`), Px/Fill/Fit, pad, gap, align, justify, equal | Clay port: flex, Fit/Grow(min,max)/Fixed, floating with z-index and attach points (dropdowns, modals, tooltips), per-axis overflow scroll with momentum | GPUI flex: row, col, Auto/Fill/Px, grow, overflow, ellipsis, split panes, tabs |
| Style | bg, fg, border, radius, shadow, opacity, hover/pressed/focused variants, theme tokens (light/dark switch with `theme_of`) | Hover/press/focus-aware style function, typed builder, seed-colour themes (6 seeds, 35 roles, 6 built-in themes) | Per-widget style fields, adaptive light/dark colours, shadows |
| Widgets | button, label, text_input, text_area, password, checkbox, slider, select, image, icon, tooltip, separator, multiple windows | button, checkbox, toggle, slider, range slider, select, input_text, color picker, modal, badge, panel, heading; **canvas** (raw raylib), image, drag | button, checkbox, text_input, textarea, rich text, image, **canvas**, panel, dialog, popover, tooltip, split, tabs, scroll, virtual_list, virtual_rows, drop_target, shortcuts, focus requests |
| Missing in ours | canvas/custom drawing, popover/menu/dropdown overlay beyond `select`, dialog, tabs, split, drag-and-drop, file drop, table/data grid, rich text | | |
| Accessibility | ids/classes for tests only | none visible | Semantic `label` on every control (also the test locator) |
| Reach | **Web works today** (HTML, SSR + hydration); desktop Linux designed; macOS/Windows not planned yet; one app moves between web and desktop by its header and frontend | Desktop on 3 OSes | Desktop: Linux/macOS (Windows per README) |

**Verdict:**
- **Our widget set is enough for forms, lists and dashboards** (the 11 examples).
- **It is worse than roc-gui for real desktop apps:** no dialogs, popovers, tabs, split panes or virtual rows with providers.
- **It is worse than Terrocotta for custom-drawn or creative UIs:** no canvas and no floating layer.
- **Our unique asset is one core for web and desktop,** which neither rival has.

---

## 8. Learning curve and Roc idiom fit

**Concept count needed for a real app:**
- **Terrocotta: about 8.** Model, Msg, update!, view, box/text, style builder, map, Task.spawn_with!. It is the most familiar (Elm) and has the fewest new ideas.
- **roc-gui: about 12.** State, Elem, render, Action (none/update/task/keyed_task/cancel/delegate), translate (3 variants), keyed_col/KeyedSeq, Access, resource handles, specs.
- **Ours: about 20.** Revised 2026-11-26: about 9 for a template app and 11 for an L3 app; several forms below are gone (section R).
  - Views: View, holes (`*_of`), Lens (and writing one), focus/each/each_sel/focus_keyed/each_shared/focus_with, `show`/`switch`.
  - Handlers: six handler modes, Ctx and its reply effects, Io, `task`/`task_of`/`load`, Remote, Task.spawn!/scope!/all!/race!/timeout!, defer!, when!, latest!.
  - Rules: the render law and the promises (capture, quiet, shape, keys, lens round-trip), plus the ownership table (5.1) and rules R1–R18.

Most of these are optional (a form app needs about 8), but the docs and examples use them early.

**Roc idiom fit.** All three use static dispatch and the 2026 syntax.

- **Ours, strengths:**
  - `?` on `Try({}, [Canceled, ..e])` unwinds a cancelled task naturally. This is the most idiomatic use of `?` and `=>` of the three.
  - Direct-style `=>` code with `var $backoff` and `while` reads like ordinary Roc.
- **Ours, weaknesses:**
  - Props are positional functions in lists (`[Dvui.pad(16), Dvui.gap(8)]`) rather than Roc records with `??` defaults, the idiom both rivals use.
  - `Ctx` reply callbacks are curried (`|r| |s| ...`).
  - `Bool.True`/`Bool.False` are spelled out where the rivals use `True`/`False`.
  - Platform modules are generic only through `Io`'s monomorphic fields.
- **roc-gui:** idiomatic records with `??`, methods on elements (`card.width(Fill).grow(True)`), nominal modules.
- **Terrocotta:** idiomatic nominal namespaces (`Todo := {}.{ Message, Model, update, view }`) and a fluent style builder, but callbacks need explicit `Box.box(...)`.

---

## 9. Maturity and risk

| | Ours | Terrocotta | roc-gui |
|---|---|---|---|
| Runs today | Web: yes (block platform, e2e suite). Desktop: engine, DVUI walk on the testing backend, scheduler in simulation; **no window, real HTTP or sockets yet** | Yes, 3 OSes, games and an IDE demo | Yes, ~17 example apps with GIFs and specs |
| Compiler exposure | 7 bugs found (`docs/gpu/roc-compiler-bugs.md`), 5 filed (#13247–#13250): a `lir_gen` crash worked around inside `Task.spawn!`, a `List.map`-over-closures miscompile that **app code must avoid**, a `lambda_solve` crash on the web `tasks.roc` at `--opt=speed` (not worked around), a boxy-lowering SIGTRAP, a `roc check` crash. Builds must use `-j1` to make crashes deterministic | One workaround (`List.sort_with` replaced in the IDE) | `Action` is a heavily boxed CPS encoding for the compiler ("cannot expand recursive aliases"); the largest app does not build at `--opt=speed` ("crashes or exhausts memory"); intermittent type-check crash on Windows |
| Pinned compiler | a520eed | f25da45 | latest nightly |
| API stability | Core API kept stable for web apps across phases 1–10; desktop API not released | 3 releases with breaking changes listed in each | rc1 to 0.1.0 changed `Action.none` to `none()`; experimental |

**A concrete, cheap finding.** Our bugs 1, 3 and 4 are **regressions in a520eed**: the report says f25da45 builds all three. Bug 2 is fixed on `main`. Terrocotta pins f25da45. Pinning ours to f25da45 until a fixed nightly appears could remove most of our compiler exposure, provided nothing in the repo depends on a520eed-only features. I did not test this.

Our architecture has more boxed closures and lambda sets per app (lifted holes and handlers, `Io` records, combinator lists) than Terrocotta's plain MVU. That makes it inherently more exposed to lambda-set specialisation bugs. roc-gui pays the same price through its CPS `Action`.

---

## 10. Where they are better, and what we should change (ranked)

### 1. Make plain handlers correct and cheap, and demote write modes to optional hints

Status, revised 2026-11-26: resolved another way. W6 replaced the write modes with labels, and C3 removed the gates (`each_eq`, `focus_eq`). The proposal below is history.

**Problem.** Correctness depends on choosing `on_click` vs `on_click_shape` vs `on_input_at` vs `on_click_list`, and a wrong "fast" choice is silent in release builds. roc-gui's opt-in `memo` and Terrocotta's "always everything" are both easier to reason about.

**Proposal.** Give `each` an equality-gated refresh. When a full write reaches an `each`, a kept item is refreshed only if its value changed. Use `==` on the item when the item type has `is_eq` (an `each_eq` variant, or the default when static dispatch finds `is_eq`). The engine already holds the old list until the keys hole runs.

- **Cost:** O(n) structural compares instead of O(n × holes) hole calls plus DOM or DVUI writes. That is cheaper, and it is exact.
- **Effect:** `on_*_shape` and most `on_*_at` uses become unnecessary. They remain as hints for huge lists. Plain `on_click(|m| ...)` is always correct, and nearly as fast.

App code after the change:

```roc
Dvui.text_input([Dvui.value_of(|m| m.draft),
	Dvui.on_input(|v, m| { ..m, draft: v }),       # was on_input_at(draft_lens, ...): no lens needed
	Dvui.on_submit(|_, m| add(m))]),                # was on_submit_shape: kept items compare equal, not refreshed
Dvui.each(todos_lens, |t| t.id, item),
```

**Open question.** The `List(a)` held for comparison is a second reference, so it may force a copy on write. The engine would need to compare before the write consumes the old list (snapshot the item values or hashes only for kept keys). The fallback is to compare a per-item fingerprint hole the user opts into. This needs a measurement before adopting.

### 2. Make widget attributes type-check per widget

Status, revised 2026-11-26: done for templates through the target schema and A+ encoders (`docs/TEMPLATE_TARGETS.md` 2). The L3 `Dvui` package is frozen and unchanged.

**Problem.** Ours fails silently on `on_slide` on a button, `checked_of` on a label, or `hover(radius(2))`. Both rivals reject these at compile time.

**Proposal.** Add a phantom widget parameter: `Attr(s, w)`.
- Generic attributes stay open: `pad : U32 -> Attr(s, w)`.
- Widget-specific attributes close it: `on_toggle : (Bool, s -> s) -> Attr(s, [Checkbox])` and `on_slide : .. -> Attr(s, [Slider])`.
- Constructors fix it: `checkbox : List(Attr(s, [Checkbox])), ..`.

There is no runtime cost, and the `El` payload is unchanged (erase with `.attrs()` inside `Dvui`). `hover` and `pressed` would take `Attr(s, [StateProp])`, built only by `bg`, `fg` and `border`.

```roc
Dvui.button([Dvui.on_slide(|v, m| ..)], [..])
# error: this list element has type Attr(Model, [Slider]) but `button` wants Attr(Model, [Button])
```

Whether `Html` gets the same treatment can be decided separately (HTML is open-ended).

### 3. Ship an app-facing test runner for async behaviour

Status, revised 2026-11-26: answered by `.scm` specs (`docs/BOINK_SPECS.md`): native and web runners built, desktop and DVUI runners open.

**Problem.** roc-gui's `(await-task)` specs with fixture servers, and its `expect-component-work` counters, are the best testing story of the three. Our `Io.scripted` drops writes, and the engine script language, seeded simulation clock and HTTP `route`s exist only in `tests/desktop`.

**Proposal.**
- **Promote the simulation host to a user command,** e.g. `app --run-script tests/search.txt`, with the existing `click`/`type`/`expect text|calls|law|tasks` vocabulary plus `route`, `sim SEED` and `advance MS`.
- **Add a pure `TestHost.run_scripted(h, lens, task!, script)`** that applies a task's writes to the TestHost model in order. This is possible in pure Roc if the scripted `Io` is a state-passing interpreter over a recorded write list rather than closures with effects. Otherwise, document the runner as the way to test tasks.

```
# tests/search.txt
sim 0
route GET /?q=roc 200 "roc-lang\nroc-ray" delay 50
type #query "ro"
advance 100
type #query "roc"          # the "ro" task is canceled in its sleep: no request
advance 400
expect text label "roc-lang\nroc-ray"
expect requests 1
```

### 4. Have one effect API in app code: tasks; keep reply effects as sugar or retire them

Status, revised 2026-11-26: designed in `docs/BOINK_TASK_WRITES.md` (task writers, `io : Io({})` plus `Writer(T)`, async handlers X2b); not built. The `submit!` below shows the older `Io(s)` form.

**Problem.** Apps see two models: `ctx.post!(url, body, |r| |s| ...)` (signup) and `ctx.run!(|io| ...)` (checks). The curried reply reads worse than roc-gui's `{ pending, run, resolve }` and than our own tasks.

**Proposal.** Add `on_click_run(pending, task!)` (and `on_submit_run`, `on_input_run`), mirroring roc-gui's `pending`. Present tasks first in the docs.

```roc
Dvui.button([Dvui.on_click_run(|m| { ..m, status: "sending" }, submit!)], [Dvui.text("Sign up")])

submit! = |io| {
	m = io.read!(|x| x)
	r = Http.post("${m.api}/signup").body(Codec.bytes("application/octet-stream"), body(m).to_utf8()).send!(io, Http.response)
	io.write!(|s| { ..s, status: match r { Ok(resp) => "sent: ${resp.status.to_str()}", Err(_) => "network error" } })
	Ok({})
}
```

This also removes the `add! = |m, _ctx|` handlers that take an unused `Ctx` (`uploads.roc`).

### 5. Widen the widget and overlay set before the window ships

Add, in this order:
1. A floating layer (`popover`, `menu`, `dialog`, anchored to a node; DVUI has floating windows and menus).
2. `tabs` and `split`.
3. `canvas(|draw| ...)` with pointer events.
4. A `table` over `each` with column widths.
5. `drop_target` for files.

Also ship the small helpers every example rewrites: `Dvui.lines(|m| List(Str))`, an `Args` helper replacing the eight copies of `arg_or`, and named theme tokens checked against the theme (`Token(Primary)` as a tag, not a string).

### 6. Smaller items

1. **Pin the compiler to f25da45 until a fixed nightly appears** (section 9), and re-run `tests/desktop/check.sh -j1`.
2. **Add a child-to-parent policy hook like roc-gui's `delegate`:** `focus_with_policy(lens, |parent, proposed| parent')`. This is for "child proposes, parent validates" (a review queue, a form section).
3. **Document the lens laws** (get-over round trip, and the take/swap/put contract for filtered lenses), and ship `Lens.filtered(pred)` built on the `lists.roc` positional setter. App authors should never hand-write that setter.
4. **Consider capabilities** (an `Access` given to `init!`, or permissions in the header) for parity with both rivals. This is low priority for UI quality.
5. **Make style a record where it helps.** For example, `Dvui.style({ pad: 16, gap: 8, bg: Token(Surface) })` returns `List(Attr)`, which gives a typed, spreadable style value like Terrocotta's builder.

---

## 11. Verdicts

The two verdict columns rate ours against each rival.

| Aspect | vs Terrocotta | vs roc-gui | Note |
|---|---|---|---|
| 1. Programming model, composition, shared state | **better** | **on par** (slightly better: in-place lenses, composables, `each_sel`; worse: no `delegate`) | |
| 2. Boilerplate and readability | **better** | **on par** (ours shorter, theirs more explicit) | |
| 2. Type safety of props and events | **worse** (L3) | **worse** (L3) | Revised 2026-11-26: templates check elements against a schema and type attribute values (A+); L3 `Dvui` unchanged |
| 3. Effects and concurrency (design) | **better** | **better** | Direct style, structured scopes, cancellation by data, combinators, HTTP abort |
| 3. Effects and concurrency (running) | **better** | **on par** [inferred] | Revised 2026-11-26: the DVUI platform runs tasks, combinators, HTTP(S) and WebSockets; roc-gui's resource breadth is still larger |
| 4. Testability without a host | **better** (UI driving + law) | **on par** [inferred] | Revised 2026-11-26: `.scm` specs with a native runner and effect steps (SP0 to SP2c); desktop runners open |
| 5. Styling, widgets | **worse** (no canvas or floating layer; Terrocotta's style builder is nicer) | **worse** (much smaller set) | Fix 5 |
| 5. Platform reach | **better** (web + desktop from one core) | **better** for web, **worse** for desktop OSes | |
| 6. Reactivity guarantees | **better** (fine-grained vs everything per frame) | **better** (holes vs boundary re-render with fresh nodes) | Revised 2026-11-26: write modes gone; L3 labels are the one promise, read by `boink check` |
| 7. Learning curve | **on par** [inferred] | **better** for templates [inferred] | Revised 2026-11-26: about 9 concepts for a template app (Terrocotta about 8, roc-gui about 12) |
| 7. Roc idiom fit | **on par** | **on par** (`?` and `=>` better; props-as-records worse) | |
| 8. Maturity and risk | **worse** | **worse** | More compiler exposure; not shipped; the pin may help |

**Overall.** The planned architecture is competitive, and in the two things that most shape app code it is ahead of both rivals:

- **Concurrency.** Real apps are mostly about time: debounce, fan-out, sockets, queues, stale results. Our task model makes them short, top-to-bottom code with no request ids, and neither rival has anything comparable.
- **Reactivity.** Our per-event work is smaller and better defined.

The programming model (continuations plus lenses, no `Msg`) is the same bet roc-gui made, independently, and both beat Terrocotta's MVU on boilerplate.

We fall behind on four things:
- **Compile-time safety of widget attributes,** where both rivals catch what we miss.
- **The write-mode vocabulary,** which makes correctness depend on performance annotations.
- **Breadth:** widgets, overlays, canvas, OS reach and capabilities.
- **Delivery and maturity:** the desktop platform does not run a window yet, and we hit more compiler bugs.

roc-gui is the real competitor: same philosophy, shipping, with a better test runner and widget set. If fixes 1–3 land with the phase 11–14 work, our apps would be shorter and more predictable than roc-gui's, with comparable safety. Without them, roc-gui offers app authors a safer and broader experience today, despite its weaker concurrency.
