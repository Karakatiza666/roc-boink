# Concepts and rules

The reference for desktop apps. [FIRST_HOUR.md](FIRST_HOUR.md) teaches the same ideas by example. The design behind them is in [docs/gpu/DESIGN.md](../gpu/DESIGN.md), sections 4 and 5. Where this page and the code differ, the code is right: please report it.

## The app

```roc
app [Model, main] { pf: platform "...", core: "...", dvui: "..." }

import core.App

main = App.{ init!, view }           # the app is one value (core's `App`)

init! : Str, Ctx(Model) => Model     # the arguments, joined by newlines (`pf.Args` reads them)
view : View(Model)                    # built once
```

`App` has the optional fields `ops`, `keep` and `dev` too. The DVUI platform draws from `ops` when the app has it (a `.boink` app; boink adds it when `main` does not name it) and lowers `view` at run time otherwise. Only a dev build (`boink dev`, which writes `dev` and `keep` into its copy) reads `keep`.

- **The view is a value.** It is built once, before the first frame. Holes (`text_of`, `value_of`, `checked_of`, `bg_of`, `show`, `switch`, the keys of `each`, the key of `effect`) are functions of the model. The host calls them again only where a write can reach.
- **A handler is a continuation**, `Model -> Model` (or `Item -> Item` inside an `each`, or `Part -> Part` inside a `focus`). It returns the next model. There is no message type and no `update`.
- **A task is a direct-style function**, `Io(s) => Try({}, [Canceled, ..e])`, that runs on its own fiber on the UI thread. It waits in place and changes the model with `io.write!`.

### The render law

For every model `m`, the live window tree equals `View.render(view, m)`, the static print of the view. Each hole is a function of the model, so a view cannot show state that the model does not hold. The checks:

- `TestHost.lawful(h)` in an `expect` (pure, `roc test`).
- Test scripts check the law after every event and every task turn (`--boink-test`).
- `--boink-check` (or `BOINK_CHECK=1`) checks it after every turn of a running app, and prints an exit check: no live allocations, tasks or tree nodes are left.

A broken law is a host bug, or one of the promises below that an app broke: a wrong hint, a lens that breaks its laws, or duplicate keys. The check names the cause ([TROUBLESHOOTING.md](TROUBLESHOOTING.md#law-violations-and-broken-promises)).

## Who owns a task

Every task has an owner. When the owner goes, the task is canceled. Nothing outlives its owner.

| Started by | Owner | Ends when |
|---|---|---|
| `Dvui.task(name, t!)` in the view | its node | the node unmounts: its `show` hides, its `switch` branch changes, its `each` item is removed, its window closes |
| `Dvui.effect(key, t!)`, `Dvui.load(key, lens, t!)` | its node and the current key (one template for every key; the task writes in the `scope` around the node) | as above, or `key(model)` changes (then a new task starts with the new key) |
| `on_click_run`, `on_submit_run`, `ctx.run!` | the handler's block (its `each` item, `show` part, or the root) | that block goes |
| `on_click_latest`, `on_input_latest`, `ctx.latest!(key, t!)` | the same, under `key` | as above, or another start with the same key, or `ctx.cancel!(key)` |
| `io.run!(t!)`, `io.latest!(key, t!)` in a task | the owner of the starting task's tree: a **sibling**, not a child | as that owner; `latest!`/`cancel!` with the key |
| `Task.spawn!(io, child!)` | the current scope of the running task | that scope ends (the task body returns, or `Task.scope!` returns) |
| `Task.all!`, `race!`, `timeout!` | a scope of that call | the call returns |
| `WebSocket.connect!` | the current scope | that scope ends (close code 1001) |

**Key tables.** `latest!` and `cancel!` keys live in a table per **anchor**: the nearest enclosing `each` item, or the top level. Every handler and task of one list item shares one table, whatever `show` or `switch` it sits in. So the key `"search"` in two rows names two different tasks, and `ctx.latest!` and `io.latest!` with one key replace each other.

**A task's `Io` is its part.** A task node inside an `each` item gets `Io(Item)`: its writes go to its own row with no id or lookup, even after the rows move. Do not reach a row through `io.focus(lens)` with a list-index lens: after a removal, it writes the wrong row (R18).

## Cancellation in plain words

- **Every wait is a cancellation point.** Once a task is canceled, its current wait and every later wait give `Err(Canceled)` at once, and `?` unwinds the task.
- **A canceled task cannot change anything.** Its `write!`, `print!`, `eprint!`, `run!`, `latest!`, `spawn!` and `connect!` are dropped. `read!` and `defer!` still work. So a stale response can never land, and you need no request ids or "is this still current" checks.
- **A write can cancel its own task.** If a task's write hides its `show`, changes its `effect` key or removes its item, the task is canceled at that write. So `io.write!(|it| { ..it, status: Done })` as the last line is always safe.
- **Swallowing `Canceled` by accident is harmless.** The next wait gives it again, and writes are dropped anyway. Still, the usual arm is `Err(Canceled) => return Err(Canceled)`.
- A canceled request is aborted on its worker. A canceled `read_line!` or `receive!` loses nothing: the line or message stays queued for the next reader.

**Waits:** `sleep!`, `yield!`, `send!`, `read_line!`, `when!`, `await!`, `all!`, `race!`, `timeout!`, the end of `scope!`, `WebSocket.connect!`, `receive!`, `receive_within!`.
**Not waits:** `write!`, `defer!`, `read!`, `now!`, `print!`, `eprint!`, `exit!`, `run!`, `latest!`, `cancel!`, `spawn!`, `send!`, `close!`, `ping!`, `pong!`, `buffered_amount!`.

Handlers never wait. Call a waiting function in a task.

## `defer!`, `when!`, scopes

- **`io.defer!(f)`** applies `f` when the current scope ends, however it ends: return, cancel or crash. Defers of one scope apply last first. Use it for "this is running" state (a status, a slot, a badge), so that a cancel never leaves the state stale. A defer is dropped only when the part it writes is gone (its item was removed). A hidden `show` does not drop it.
- **`io.when!(f)`** waits until `f(model)` is `Ok(a)`, and gives `a`. It checks once at once, then again after each write to the model. It is level-triggered: it sees the model after a write, not every value in between. Use it for a task that follows the model without being restarted, such as a scheduler that fills free slots, a socket that syncs subscriptions, or a submit that waits for checks.
- **`Task.scope!(io, body!)`** opens a narrower scope. When `body!` returns, its defers apply, and its children and connections that still run are canceled and have ended. A reconnect loop opens one scope per connection.

## The rules

The platform's guarantees (DESIGN.md 5.2), in plain words. The ones you will use every day are **R3, R4, R6, R7, R8 and R11**.

| # | Rule |
|---|---|
| R1 | **One Roc thread.** Only one piece of Roc code runs at a time. A task's code between two waits is atomic: a `read!` then a `write!` with no wait between them cannot be interleaved with a handler or another task |
| R2 | **Waits** are the cancellation points (the list above). Handlers never wait. `receive!` outside a task crashes with "WebSocket.receive! waits: call it in a task" |
| R3 | **Writes apply at once**, in program order, in place, through the task's part. The view refreshes after each write as after a handler. A `read!` after a `write!` sees it. A write to a part that is gone is dropped |
| R4 | **Handler first.** A handler's own write applies before any task it starts runs. The task's first `read!` sees it (`on_click_run`'s `pending`) |
| R5 | **Order.** Completions resume tasks in the order they complete. In the simulation host, same-time completions are ordered by a seed (`--boink-seeds` tries many) |
| R6 | **Cancel** reaches the task and its descendants (spawned children, their children, its scopes' connections). Their waits give `Canceled`. Their writes, prints and starts are dropped. `read!` and `defer!` still work. Siblings started with `io.run!`/`io.latest!` are not descendants |
| R7 | **A write that makes its own task stale cancels it at that write**: its `effect` key changes, its `show` hides, or its item is removed |
| R8 | **Defers** apply when their scope ends, however it ends, last first. A defer is dropped only when its part is gone |
| R9 | **Stale reads.** A task whose block was freed reads the part as it was at that moment. It never crashes |
| R10 | **`when!`** yields first (a cancellation point), then reads. While `f` gives `Err`, it sleeps until the next model write. A loop whose own write keeps its condition true runs once per frame and does not freeze the UI |
| R11 | **Keys.** `latest!(key)` cancels the running task with that key in its key table, then starts the new one. `cancel!(key)` cancels it. `ctx.debounce!` uses the same table |
| R12 | **Errors.** A task that ends with `Err(Canceled)` is quiet. Any other `Err` is printed on standard error as `task failed [path]: <error>`, where the path is the task's names and keys (`chat socket > typing alice`). Errors that a user should see go into the model |
| R13 | **Fairness.** Cooperative. Each loop turn runs tasks for at most 8 ms, then draws a frame. Put `io.yield!()?` in a long computation |
| R14 | **Crash.** A `crash` or stack overflow in a task abandons that task and its ancestors up to the root of its tree. Their children and connections are canceled and their defers apply. One line is logged, and the app runs on. A crashed `task` node does not restart. A crash in a handler, a hole or a defer (the main stack) ends the app |
| R15 | **Limits.** At most 10,000 live tasks; a start over the limit is canceled at once. Watchdog: a canceled task that waits 100 more times, or runs 100 ms without ending, is abandoned (its memory leaks, and a line is logged) |
| R16 | **stdio.** `print!`/`eprint!` queue lines for a writer thread. Lines keep their order across tasks. A stale task never prints |
| R17 | **Exit.** Closing the main window (when it has no `on_close`) or `io.exit!(code)` cancels every task, lets defers and socket closes run for up to 2 s, flushes stdout and stderr, and exits with the code (0 for a window close) |
| R18 | **Index lenses.** Do not `io.focus` a list index. Use the item's own `Io` (a task node in the item) |

## Gates, hints and lists

**Gates.** `Dvui.each` and `Dvui.focus` are gated by `==`. After a write, an unchanged list costs one comparison and no keys call. A changed list redraws only the items that are new or not `==` to their old value. So plain handlers are cheap, and you rarely need anything else. They need `==` on the item or part type:

| Use | When |
|---|---|
| `Dvui.each(lens, key, item)` | a list stored in a field **or** computed by the lens (`Lens.filtered`), items with `==` |
| `Dvui.each_computed(lens, key, item)` | the same as `Dvui.each`, under the name `Html` and `Lift` use for a computed list |
| `Dvui.each_any(lens, key, item)` | a list whose items have no `==` (a function inside); every item redraws after a write from outside the list |
| `Dvui.each_policy(lens, key, policy, item)` | the parent checks or revises every write from an item ([parent policies](#parent-policies)) |
| `Dvui.focus` / `Dvui.focus_any` | a part with or without `==` |
| `Dvui.focus_policy(lens, policy, view)` | a part whose writes the parent checks or revises |
| `Dvui.memo(project, view)` | a read-only view of a derived value (a chart, a summary): it redraws only when `project(model)` changed |
| `Dvui.each_sel(lens, key, sel_lens, item)` | a list with one selected key: a change of selection redraws exactly two items |
| `Dvui.each_shared`, `each_with`, `focus_shared`, `focus_with` | items that also read shared state ([COOKBOOK.md](COOKBOOK.md#shared-state)) |

**Filtered lists.** `Dvui.each` keeps every item write in place: an effectful item handler (`on_click_run`, `on_*_with`) and a task node in the row read their item where it is and write it back there. So any lawful lens round-trips, also `Lens.filtered`. The item is shared with the list while such a handler runs, so its write copies the parts of the item it changes: an append to a list inside the item copies that list (one allocation of its size for each write). `Dvui.each_any` (`Lift.each`) does the same. `Remote` has `==`, so a part that holds one can use the gated forms.

**Signed zero.** `==` says `0.0 == -0.0`, but they print differently. An item that changes only from one to the other keeps its old text. Use `each_any` or `focus_any` where that matters.

**Hints and labels** (rarely needed) are methods on a handler prop. They promise something about the write, so the host can skip even the `==` pass of a very large list:

```roc
Dvui.on_input(|v, m| { ..m, draft: v }).writes("draft")   # writes only `draft`: holes that do not read it are skipped
Dvui.on_submit(|_, m| add(m)).keeps_items()               # adds, removes or moves items; changes no kept item
```

`Dvui.scope(labels, view)` names what a part reads and writes. The DVUI host has read and write sets, so the labels say what a write touched (`.quiet()` is gone since C4c).

A wrong hint or label leaves the view stale. With `--boink-check` the check host reports it as a broken promise.

**Keys are unique.** The keys of one `each` must be unique among its items. This is the one rule that you must keep yourself; the check host names the duplicate.

## Lens laws

A lens is `Lens.new(get, over)`, where `over : s, (a -> a) -> s` changes the part in place. There is no `set`: get-then-set would copy the model.

| Law | Meaning | If broken |
|---|---|---|
| get-over | `lens.read(lens.modify(s, f)) == f(lens.read(s))` | a hole does not show what the handler wrote |
| over-identity | `lens.modify(s, \|a\| a) == s` | starting a task in an item (which writes the item back unchanged) changes the model |
| over-over | modifying with `f` then `g` equals modifying once with `\|a\| g(f(a))` | replies and task writes do not compose |
| in place | `over` gives `f` a part that is unique when `s` is | only speed suffers (copies) |

A field lens, `Lens.new(|m| m.x, |m, f| { ..m, x: f(m.x) })`, keeps them all. Filtered lenses keep get-over for writes that keep the filter true; an item that stops matching leaves the view, as intended. `Lens.compose(outer, inner)` and `Lens.shared({})` / `Lens.local({})` / `Lens.with_shared` build lenses from lenses. Ready-made lenses:

| Lens | Does |
|---|---|
| `Lens.filtered(items, keep, key)` | the items for which `keep(model, item)` is true; a write merges the new visible list back by key (hidden items keep their places, a new item goes after its predecessor). Keys unique |
| `Lens.find(\|t\| t.id == id)` | `Lens(List(a), Try(a, [Missing]))`: the first matching item, for `focus_try` or `Io.focus` (rule R18: never an index) |
| `Lens.case(split, wrap)` | `Lens(s, Try(a, [Other]))`: one case of a tag union, for `focus_try` |
| `lens.put(s, a)` | replace the part (a set) |
| `Lens.lawful(lens, sample, f)` | the three laws on one sample, for an `expect` |
| `Lens.map_local(p, f)`, `Lens.map_shared(p, f)` | change one side of a `Lens.Shared` part: `Lens.map_local(p, \|l\| { ..l, note: v })` |

## Parent policies

A child writes only its own part. When the parent must check, revise or route what the child did, give the scope a **policy**: a function of the whole model that runs after every write from inside the child (a handler, a reply, a task write). It runs in place, with no copy.

```roc
Dvui.focus_policy(card_lens, review, card_view)

review : Model -> Model
review = |m|
	if m.card.draft <= 3 {
		{ ..m, accepted: m.card.draft }                    # accept
	} else {
		{ ..m, card: { ..m.card, draft: m.accepted } }     # veto: back to the accepted value
	}
```

- **Veto** without a copy: keep the committed value beside the draft, and let the policy reset the draft.
- **Requests:** the child sets a field of its own part (`open : [None, Open(Str)]`), and the policy routes it to a sibling and clears it.
- `Dvui.each_policy(lens, key, |key, m| ..., row)` is the list form: the policy gets the key of the item that wrote (also for its removal). It may change other items, so after an item write every kept item is compared.

## Tag-union state

`Dvui.switch_on(|m| page_id(m.page), [HomeId, CountersId, AboutId], page_view)` picks a branch by a value with `==`, so a misspelled case is a type error (a `switch` key string is not checked). A value missing from the list shows nothing. For the state inside a case, `Dvui.focus_try(page_lens.compose(Lens.case(|p| match p { Counters(c) => Is(c), other => Isnt(other) }, |c| Counters(c))), counters_view)`. A tag is not a function value, so `wrap` is `|c| Counters(c)`.

## Components

A component is a type module, `Counter.roc`: `Counter :: [].{ Model, init, actions, a view }`. Its actions are plain named functions (`Counter.inc : Counter.Model -> Counter.Model`), so `expect` tests call them with no view and no host. The parent mounts the view with `Dvui.focus(lens, Counter.ui)` and routes no messages. See `examples/dvui/pages_l3.roc` and `examples/dvui/Counter.roc`. Give the view another name than `view` (it would shadow the app's `view`), and do not give a type alias and a nominal type the same name in one module (the compiler crashes). Name the app's non-trivial handlers too (`add`, `review`) and test them the same way.

## Handlers that start tasks (`Ctx`)

`on_click_with(|m, ctx| ...)` (and `on_input_with`, `on_submit_with`, `on_focus_with`, `on_with`) give a handler a `Ctx(Model)`:

| Call | Does |
|---|---|
| `ctx.run!(t!)` | start `t!` after this handler (it sees the handler's write), owned by the handler's block |
| `ctx.latest!(key, t!)` | the same under `key`: the running task with that key is canceled first |
| `ctx.cancel!(key)` | cancel the task with that key |

`Ctx` also has callback effects (`after!`, `debounce!` and more). They exist for the web platform. On the desktop they run as tasks, but new code should use tasks: the web block platform runs `Io` tasks too, and `Html` has the same task handlers and task nodes (`on_click_run`, `on_click_latest`, `on_input_latest`, `on_submit_run`, `task`, `effect`, `load`). `pf.Task` and `pf.WebSocket` run on the web too; the file, process and stdin kinds are desktop-only.

## `pf.Task`

| Call | Does |
|---|---|
| `Task.spawn!(io, child!)` → `fut`; `fut.await!()` | start a child now, wait for its result later (any number of times) |
| `Task.scope!(io, body!)` | run `body!` in a new scope (children, connections and defers end with it) |
| `Task.all!(io, children)` | all at once, results in order; the first error cancels the rest |
| `Task.race!(io, children)` | all at once; the first to end gives the result, the rest are canceled |
| `Task.timeout!(io, ms, child!)` | the child's result, or `Err(TimedOut)` after `ms` (the child is canceled) |

`Io.scripted(model, routes)` runs a task's logic with no host, from a small effectful program (an `expect` cannot call a task: tasks are effectful). HTTP answers come from the routes, sleeps return at once, `read!` sees `model`, writes are dropped, a `when!` that is not true at once gives `Canceled`, and the combinators run their children in order. See `tests/dvui/scripted/tasktest.roc`. It checks what a task returns. To check what it did, use `--boink-test` ([TESTING.md](TESTING.md)).

## Layout

The desktop lays a window out with CSS: flexbox, grid, block and absolute positioning, computed by the host's Zig port of Taffy 0.15 (`zig/taffy`, a Rust layout library; the port passes Taffy's 4,688 fixtures, whose expected boxes come from Chrome). DVUI then draws and handles input at the boxes this layout gives. The same rules hold for the typed props and for CSS from `class`, `style` and `stylesheet`; they are two ways of writing the same CSS.

| Typed | CSS |
|---|---|
| `row`, `column` | `display: flex` with `flex-direction: row` / `column` |
| `flow` | a wrapping flex row (`flex-wrap: wrap`) |
| `grid(n, ..)`, `grid_cols([..])` | `display: grid`, `repeat(n, minmax(0, 1fr))` or the tracks (`Px` px, `Fill` `1fr`, `Fit` `auto`, `Pct` %) |
| `stack` | a one-cell grid; `anchor` is the child's self alignment |
| `gap(n)` | `gap: npx` |
| `align(a)`, `align_self(a)` | `align-items`, `align-self` (`Start`, `Center`, `End`, `Stretch`) |
| `justify(j)` | `justify-content` (`Between` is `space-between`, `Evenly` `space-evenly`) |
| `width(Px(n))`, `height(Px(n))` | `width`/`height` of the border box (padding and border inside) |
| `width(Fill)` (in a row; `height(Fill)` in a column) | `flex: 1 1 auto`: grows from its content size into the free space |
| `Fill` on the cross axis | `align-self: stretch` |
| `equal({})` | every child `flex: 1 1 0` with no min size: equal slots, which the children fill |
| `width(Pct(n))` | `width: n%` |

**The one rule to remember: who stretches.** A row or column made with the typed props puts its children at the start of the cross axis, as if a user-agent sheet said `row, column { align-items: flex-start }` (a button centres its content). A child stretches only when it asks (`Fill` on that axis, `align_self(Stretch)`) or its parent does (`align(Stretch)`). A box laid out by your CSS, one whose `display` comes from a stylesheet or `style("display: flex")` (Tailwind's `flex`, `grid`), uses CSS's own initial values instead: `align-items: normal`, so its items stretch, exactly as in a browser. That is why a Tailwind view looks the same on the desktop as in Chromium, and a typed view looks as it always did. CSS also decides the details: an explicit cross size beats stretching (`height(Px(16))` in an `align(Stretch)` row stays 16 px), a grid's items fill the width of their column (`justify-items: stretch`; `justify(Center)`/`End` on the grid, or `justify-self` in CSS, places them instead) and sit at the top of their row, and a margin or `position: absolute` from CSS is laid out (no check line).

**What is measured.** Text and labels are measured with the window's fonts (wrapping at the width they get with `wrap(Words)`); a widget that DVUI composes (select, checkbox, slider, expander, tabs, image, table, ...) is as large as DVUI's own natural size for it, rounded to whole pixels. When such a widget appears for the first time, the layout settles in the next frame (DVUI has the same one-frame lag for its own widgets).

**The old layout.** Until this release DVUI's own box model laid windows out. It is **deprecated**: `Dvui.layout(Dvui)` on a window, or `BOINK_LAYOUT=dvui` in the environment for every window, brings it back for one release while you move an app over; then it is removed. The differences you may see: the children of an `equal` row fill their slots, a grid's text cells stretch to the column, an explicit height beats `align(Stretch)`, a `range_slider` is as tall as a slider (24 px, not 4), a widget's box (what tests click and drag in) no longer includes the gap before it, and text heights are whole pixels (DVUI's 15.97 px line is 16). TROUBLESHOOTING.md, "The layout changed", lists the fixes.

