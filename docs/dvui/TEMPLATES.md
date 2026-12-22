# Templates on DVUI

A DVUI app can write its view as a `.boink` template in place of `Dvui.roc` calls. boink compiles the template to a Roc module with a `view : View(Model)`, and the DVUI platform lowers that view as it lowers a `Dvui.roc` view. The examples are in `examples/dvui/` (`counter`, `todos`, `fade`); the CI step `dvui-tpl` builds the three and runs their scripts. The design is `docs/TEMPLATE_TARGETS.md` (step T8) and `docs/BOINK_SCHEMA.md` sections 17 and 18.

## The app

| File | Content |
|---|---|
| `app.roc` | the header `app [Model, main]` with the platform line `pf: platform ".../platforms/dvui/main.roc"` and the package aliases `core` and `dvui`; `view = Counter.view` and `main = App.{ init!, view }` |
| `Counter.boink` | `<script lang="roc">` (the `Model` type and helpers), `<script module lang="roc">` (`init!`), then the markup |
| `counter.txt` | a test script (the format of [TESTING.md](TESTING.md)) |

The platform line selects the DVUI schema (`packages/dvui/boink.zon`). `--target=dvui` does the same for a file with no `app.roc` near it.

| Command | What it does |
|---|---|
| `zig-out/bin/boink build --roc=tools/roc/roc --target=x64glibc --opt=speed --output=app.a examples/dvui/counter/app.roc` | compiles the templates into a staged copy (`.boink/`, ignored by git), runs `roc build` and maps roc's errors to the `.boink` lines |
| `zig-out/bin/boink check --roc=tools/roc/roc examples/dvui/counter/app.roc` | the same with `roc check` |
| `zig-out/bin/boink emit examples/dvui/counter/Counter.boink` | prints the generated `Counter.roc` (the build's copy is `examples/dvui/counter/.boink/app/Counter.roc`) |
| `zig build dvui-tpl` | builds the examples of examples/dvui (counter, todos, fade, window, search, rows, swap, cards) with boink and runs their scripts on the headless host (it skips the `dvui` lines) |
| `zig build dvui-test-walk -Ddvui` | also builds window and fade with boink and runs their scripts on the DVUI walk host, with the `dvui` lines (docs/dvui/TESTING.md) |

## The vocabulary

The DVUI schema is closed. A name that is not in it is a boink error at its `.boink` line, with a hint.

| In the template | Rule | Error |
|---|---|---|
| element | a tag of the DVUI host: `window`, `row`, `column`, `text_input`, `checkbox`, ... (`_` is a tag character) | `UNKNOWN ELEMENT` |
| attribute | a prop of the host (`pad`, `gap`, `font_size`, ...) | `UNKNOWN ATTRIBUTE` |
| `on<event>` | `onclick`, `oninput`, `onchange`, `onsubmit`, ... | `UNKNOWN EVENT` |
| static word | `align="center"`, `weight="700"`, `wrap="words"`, `axis="y"`: one of the words of the prop | `UNKNOWN VALUE` |
| typed value | `width={Fill}`, `pad={Xy(8, 4)}`, `fg={Token(TextMuted)}`, `gap={8}`, `wrap={Words}`, `cursor={Pointer}`: the value goes through the encoder of the prop (`Style.size_wire`, `Style.wrap_wire`, `Color.to_wire`, `U32.to_str`; the list is `packages/dvui/boink.zon`, `typed`) | a `roc check` type mismatch at the `.boink` line |
| `xs = xs.swap(i, j)`, `append`, `prepend`, `drop_at`, ... in a handler | an edit statement (docs/BOINK_WRITES.md 3.4): the handler reports each edit (`Ctx.edit!`), the platform passes it to the engine (`Host.edit!`), and the each moves, mounts or frees its items with no keys call. Example: examples/dvui/swap, also with item awaits (SW1: before it the platform dropped the reports, so the list kept its old items and the check reported "a key of an each changed"). The `swap` steps of examples/dvui/rows and of the golden tests/boink/target_dvui_await_item call no hole (SW1b; before SW1b they used a named function, a plain write of the list, and called the holes in the list's scope) | as on the other targets |
| `bind:value={p}` | `text_input`, `text_area` (`Str`, the input event); `slider` (`F64`, the change event) | `BIND` on another element: the message names the elements |
| `bind:checked={p}` | `checkbox`, `toggle` (`Bool`) | the same |
| `bind:selected={p}` | `select`, `radio_group`, `tabs` (`Str`, the key) | the same |
| `class="..."`, `class:name={cond}` | the classes of the host's stylesheet | - |
| `{#each xs as x (x.id) lazy}`, `lazy={{ initial: 30, overscan: 2 }}`, `onrange={\|r\| shown = r}` | a lazy list (docs/TEMPLATES_DESIGN.md 5.13): the engine mounts only the rows at places `[start, end)` of the list, and the row that holds the focus. The each is in a `scroll`, or in the only `column` or `row` of a `scroll`. The host (`cull.zig`) walks the mounted rows, measures them, sizes the space before and after them from the length of the list and the mean row height, and asks the engine for the rows that come into view, with `overscan` places on each side. A scroll writes no model and calls no handler of a row. The first row in view stays in its place when rows come or go above it. `onrange` gets the places in view, once for each frame in which they changed. `ctx.scroll_to!(selector, Key(k) or Index(i), Start or Center or End or Nearest)` sets the offset of the list at or in the first element that `selector` names. On the headless host (no layout) the first `initial` rows are mounted. Example: examples/dvui/lazy. `Dvui.each_lazy` is the same in Roc | `LAZY PLACE`: the parent is not a `scroll`, `column` or `row`, or the `column` or `row` is not the only child of a `scroll`; `LAZY OPTION`, `EACH` as on the other targets |
| `{#each xs as x (x.id) lazy}` | a lazy list (docs/TEMPLATES_DESIGN.md 5.13): the walk of the `scroll` draws only the rows in view and sizes the leading and trailing space from the length and the mean row height. `lazy={{ initial: 100 }}` sets the rows that are mounted before the first frame (50 by default); `onrange={\|r\| shown = r}` gets the rows in view. The same template on web and macOS mounts only the rows in view too. | `LAZY PLACE`: the parent is not a `scroll`, `column` or `row`, or the `column` or `row` is not the only child of a `scroll` |
| `{#each users as (id, u), i (id)}`, `{#each tags as t (t)}`, `{#each 0..<n as k (k)}` | an each over any value with `iter` (docs/TEMPLATES_DESIGN.md 5.12a, GUIDE "Lists of any value"), with tuple and record patterns. Read-only: the DVUI view reads an item by making the list from the source, O(n) for each item read, so it is fine up to a few hundred items; a List field with a plain item name keeps its O(1) reads and its writable items. The same template on web, Blitz and macOS reads the same way | `EACH WRITE` (a write to an item or a name of a pattern, `bind:`, `drop`, `select=`), `EACH PATTERN` (a pattern that can fail), `WINDOW` as on the other targets |

A typed value needs the package alias `dvui` in `app.roc`: the generated module imports `dvui.Style` and `dvui.Color`.

## Animation directives

The engine of the DVUI schema is `dvui.Tween` (`packages/dvui/Tween.roc`, `docs/ANIMATION_ENGINES.md` E8). Each directive is a static attribute from a call of `Tween`, and the generated module imports `dvui.Tween`. The value must not read the model.

| In the template | Generated Roc | Note |
|---|---|---|
| `in:fade` | `Tween.intro(Tween.fade({}))` | the attribute `data-boink-in` |
| `out:fly\|global={{ y: 20 }}` | `Tween.outro(Tween.fly({ y: 20 }).global())` | `data-boink-out`; `\|global` also plays when a parent block goes |
| `transition:slide\|always={{ axis: X }}` | `Tween.transition(Tween.slide({ axis: X }).always())` | `data-boink-t`; `\|always` also plays under reduced motion |
| `in:custom={{ frame: \|t, _u\| { alpha: t } }}` | `Tween.intro(Tween.custom({ frame: ... }))` | 26 samples of `frame` |
| `in:spin`, with `spin : {} -> Tween` in the `<script>` | `Tween.intro(spin({}))` | a user kind; a script name comes before a built-in |
| `animate:flip` on the root element of a keyed `{#each}` item | `Tween.animate(Tween.flip({}))` | `data-boink-animate`; elsewhere the boink error `PLACE` |
| `play:fade\|forever\|alternate={{ duration: 800 }}` | `Tween.play(Tween.fade({ duration: 800 }).forever().alternate())` | `data-boink-play`; a loop while the node is there (guide: "A loop on the desktop with DVUI is `play:`") |

| Kind | Options (default) |
|---|---|
| `fade` | `duration` (400), `delay` (0), `easing` (`Linear`) |
| `fly` | `x`, `y` (px, 0), `opacity` (0), `duration`, `delay`, `easing` (`OutCubic`) |
| `slide` | `axis` (`Y` or `X`), `duration`, `delay`, `easing` (`OutCubic`) |
| `custom` | `frame` (`t, u -> Tween.Frame`, required), `duration`, `delay`, `easing` (`Linear`) |
| `flip` (`animate:` only) | `duration`, `delay`, `easing` (`OutCubic`) |

| Error | Where |
|---|---|
| `in:scale`, `in:blur`, `in:css` (kinds of `html.Anim` only) | `roc check`: `dvui.Tween` has no such function, at the arg |
| a frame field that does not exist (`{ alpa: 0 }`) | `roc check`: a type mismatch at the value |
| an `html.Anim` value (`spin : {} -> Anim`) | `roc check`: a type mismatch at the arg |

The DVUI host plays the specs (step E8c, `platforms/dvui/host/tween.zig`): each frame the values of the play (alpha, offset, size fraction) at `easing(p)`; a leaving node stays, drawn but not hit, until its outro ends; shown again during it, it comes back from where it is; reduced motion shows it at once unless `|always`. The example `examples/dvui/fade` (a fade-in and a leave) runs in the `dvui-tpl` step (headless) and in the `dvui-test-walk` step (DVUI's frames); its script `fade.txt` checks the values with `expect tween` and `expect leaving` (docs/dvui/TESTING.md).

FLIP (`animate:flip` on the root element of a keyed `each` item; in L3 `Dvui.animate_items(Tween.flip({}))`, step E8e): when a refresh of the list inserts, removes or moves items, each item that moved is drawn at the place it was drawn at in the last frame and plays to its new place; moved again during the play, it starts from where it is drawn. Reduced motion moves it at once unless `|always`. One play per node: an item that plays its `in:` or `out:` at that moment does not also move. **A leaving item stays in the flow** (DVUI has no absolute place, unlike the web, where it leaves the flow at its place): it fades out where it is, and the items after it move up, at once, when its outro ends. The headless host (`dvui-test-engine`, `--boink-test` without DVUI) has no layout, so nothing moves there.

## From `Dvui.roc` to a template

| `Dvui.roc` | Template |
|---|---|
| `Dvui.row([Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)], [...])` | `<row pad="16" gap="8" align="center">...</row>` |
| `Dvui.label([...], [Dvui.text_of(\|m\| m.count.to_str())])` | `<label>{count}</label>` |
| `Dvui.on_click(\|m\| { count: m.count + 1 })` | `onclick={\|_\| count = count + 1}` |
| `Dvui.value_of(\|m\| m.draft)` and `Dvui.on_input(\|v, m\| { ..m, draft: v })` | `bind:value={draft}` |
| `Dvui.checked_of(\|t\| t.done)` and `Dvui.on_toggle(\|b, t\| { ..t, done: b })` | `bind:checked={todo.done}` |
| `Dvui.on_submit(\|_, m\| add(m)).keeps_items()` | `onsubmit\|shape={\|_\| model = add(model)}` |
| `Dvui.each(todos_lens, \|t\| t.id, item)` | `{#each todos as todo (todo.id)} ... {/each}` |
| `Dvui.on_click_remove({})` in an item | `onclick={\|_\| drop(todo)}` |
| `Dvui.title_of(\|m\| "Todos (${left(m).to_str()})")` | `title="Todos ({left(model)})"` |
| `Dvui.scroll(Vertical, [...], [...])` | `<scroll axis="y">...</scroll>` (or `axis={Vertical}`, a hole) |
| `Dvui.style(Style.new.pad(16).gap(8).bg(Token(Surface)))` | `pad="16" gap="8" bg="@surface"` |
| `Dvui.styled(\|st\| ... if st.hovered Token(PrimaryWeak) ...)` | `hover:bg="@primary_weak"` (the prefixes `hover:`, `pressed:`, `focused:`, `disabled:`) |
| `Dvui.theme_of(\|m\| if m.dark Theme.dark else Theme.light)` | `theme={(if dark Theme.dark else Theme.light).to_wire()}` |

## Hole calls

The DVUI platform lowers the template's `view` (`Template.lower_checked`, decision D7 of `docs/TEMPLATE_TARGETS.md`). The DVUI schema has `.lowering = .view`, so boink writes the labels into that view (step DL): a label scope around each part that reads the model, and the write labels after the event of each handler. The web and desktop platforms take the same sets as masks in `ops` (`docs/BOINK_WRITES.md` 3.1); a DVUI module has no `ops`.

| Part of the template | What boink writes in the view | Its labels |
|---|---|---|
| an element with holes (attributes, or `{...}` text directly in it) | `boink_scope("/todos /dark", View.node(...))` | the union of the read sets of its holes: they share one set. When its holes do not all read one set, each direct text hole has its own scope and the element's scope is the union of its attribute holes only (SC1) |
| a direct text hole of an element whose holes read different sets (SC1) | `boink_scope("/rows.n", TextOf(...))` | its read set: `<button>{row.name}: {row.n}</button>` gives `/rows.name` and `/rows.n`, so a write of `rows[].n` does not call `{row.name}` |
| `{#if}`, `{#if} ... {:else}`, `{#key}` | a scope around the `Show` or `Switch` | the read set of its hole; a branch starts at the root again |
| `{#each}` | a scope around the `Each`, then the stored mark `=` | the keys set; with `select=`, a pair `/keys\|/hole` |
| `<boink:media feature="prefers-color-scheme">` or `"prefers-reduced-motion"` | a `media` subscription, as `Dvui.on_scheme` and `Dvui.on_reduced_motion`; `on={\|v\| ...}` gets `"dark"` or `"light"`, `"reduce"` or `"no-preference"`, at the mount and on each change | its write set |
| `<boink:frame>` | a `frame` subscription, as `Dvui.on_frame`; `on={\|t\| ...}` gets the frame time in ms (an `F64`) on each frame while mounted. Put it in `{#if v.moving()}` | its write set |
| `<boink:every>` and the other subscriptions | a scope around the `Sub` | its write set |
| a handler | the labels after its event: `boink_on("change /todos[].done", 0, 3)` | its write set; `/` (all) inside a scope |
| a component | the scope of its place, in the module that uses it, and its write base | the read sets of its props and the lists around it; the base is its state's path |
| a node in a component (AW14b) | a relative scope: `boink_scope("n", ...)`; `/@part` for a part node that reads only part values | the paths of its state that it reads; the engine joins them to the use's write base. A node that reads a prop or `model` has none (it reads the use's scope), and a node that holds one has none either (the nesting rule) |
| the content of a component use (JF7: `<Card state={a}>...</Card>`, `{#snippet name(x)}`) | a field of the slot record, the third argument of `Card.view`: a list of views, or a function of the arguments and the each depth. In an app each root is `Keyed("\u(1)/", Keyed("\u(2)/", ...))`; in a component it is `Keyed("\u(3)Module", ...)` | the labels in content are those of the template that writes it: the marks give the label scope `/` and no write base (an app), or the scope and base of the component that writes it |

A scope is written only where its labels differ from the scope around it. Each label is absolute (`/todos`), so a scope inside another does not join with it. `boink explain` shows each element whose holes share a set: `Todos.boink:31:1  scope  <window>  reads todos dark (title and theme share it)`. A text hole with its own scope is not in that row; its `hole` row gives its set.

Hole calls per step, from the scripts (the `Dvui.roc` numbers are from `tests/dvui/scripts/counter_dvui.scm` and `todos.scm`):

| App, step | `Dvui.roc` | Template, before DL | Template | Why |
|---|---|---|---|---|
| counter, mount | 1 | 1 | 1 | - |
| counter, a click | 1 | 1 | 1 | the counter has one hole |
| todos, mount | 5 | 5 | 5 | - |
| todos, typing (5 times) | 1 | 5 + 2 n | 1 | the value hole |
| todos, Enter adds an item (`\|shape`, 4 times) | 7 | 7 | 7 | the add writes all: the 5 holes outside the list and the new item's 2 |
| todos, Enter with an empty title (1 time) | 5 | 5 | 5 | the same, with no new item |
| todos, toggle an item (3 times) | 6 | 7 | 4 | the title and theme holes (they share the window's set), the footer and the item's checkbox hole; the keys hole does not run (the item label `todos[].done`). The item's `{todo.title}` reads `/todos.title` alone, so it does not run either (AW13; before AW13, 5) |
| todos, remove an item (4 times) | 4 | 5 | 4 | the title, theme, footer and keys holes |
| todos, the theme button (2 times) | 2 | 9 | 2 | the window's 2 holes |
| counter, the whole script (6 events) | 6 | 6 | 6 | - |
| todos, the whole script (19 events) | 76 | 131 | 70 | 8 % less than `Dvui.roc` (before AW13, 73) |

Rules that follow from this:

| Rule | Why |
|---|---|
| A helper can take the model or a field: `left : Model -> U64` and `{left(model)}`, or `left : List(Todo) -> U64` and `{left(todos)}`. Give it a type annotation | boink reads what a function of `<script>` uses of its parameter: both read `todos.done`, so the hole runs only after a write of it. With no annotation, `todos.keep_if(...)` in it reads all of `todos`. A function of the template's own `<script module>` is followed too, called as `{left(model)}` or `{T.left(model)}` (`T` is the module name). boink does not follow a function of another module: give it the field it reads, `{Todos.left(todos)}` reads `todos`, while `{Todos.left(model)}` reads all. A value of the whole template is such a function: `{@const}` stands only in a block (`{#if}`, `{#each}`, `{#await}` part, `{#key}`, `{#snippet}`, `{:case}` body, the content of a component use), and at the root it is the error CONST PLACE |
| Put attribute holes that read different fields on different elements when one of them is costly | the attribute holes of one element share one set (a hole of the view has no set of its own): a write of one field runs every attribute hole of the element. Text holes do not need this: a text hole whose set differs from the others of its element has its own scope (SC1) |
| Write a constant as a static value (`width="fill"`, `pad="8 4 8 4"`), not in braces (`width={Fill}`) | a value in braces is a hole |
| Use braces for a value that reads the model (`width={if wide Fill else Px(320)}`) | the encoder types it; this is the reason for a typed prop |

## `{#await}` on DVUI (AW6.1a)

`{#await}` works in a DVUI template as on the web (rules: [docs/TEMPLATES_DESIGN.md](../TEMPLATES_DESIGN.md#43-blocks-and-directives) 4.3). The DVUI host starts the task, cancels it on a new key, and settles the part (`lower_await_checked` in `platforms/dvui/main.roc`). Golden: `tests/boink/target_dvui_await` (script `loads.txt`); item tasks: `tests/boink/target_dvui_await_item` (script `items.txt`, AW9.3); in a component: `tests/boink/target_dvui_await_comp` (script `comps.txt`, AW6.3d). Example: `examples/dvui/search` (script `search.txt`, step AW6.1b: the hole calls of each step, a canceled slow task, a `{:catch}` part, the short form, `Ctx` handlers in a pending and a settled part, an await in an `{#if}`); item tasks: [`examples/dvui/rows`](../../examples/dvui/rows/Rows.boink) (script `rows.txt`, AW9.3: each row's task and the nested task in its `{:then}` part bound to their own row, a field the task does not read calls only its labels and starts nothing, a reorder starts nothing, a write of `q` restarts that row's task then its nested task, a drop cancels a running outer and nested task with no stale settle); in a component: [`examples/dvui/cards`](../../examples/dvui/cards/Cards.boink) (script `cards.txt`, AW6.3d: each use's task bound to its own state and prop, a `{:catch}` part's handler restarts its use only, a prop every use reads restarts all, a drop cancels).

| Part | What boink writes into the view |
|---|---|
| The await | `Await(key, pending, start)` in a label scope of the key's read set (`/key`): only a write of a field that the key reads calls the key hole. A key that reads nothing (the short form, a constant `key=`) is in `/@part`, so no write calls it |
| The await of an item task (AW9.3) | The default key's scope is the paths the task reads (`/rows.q`), not the list around it, so a write of another field of the item (`rows[].n`) does not call the key hole. The start binds the item from the call (the model and the env of the await's block) |
| A settled part | The labels of AW5: the part root in `/@part`, a scope for each direct text hole that reads a field (`/count`), handler labels (`click /retry`). A hole that reads only part values is not called by a write |
| A `Ctx` handler | Its element is in the root scope `/`, so its replies and tasks write all (in the pending part too): every live hole is called (`search.txt`: 9 in the settled part, 6 in the pending part) |

| Limit | Plan row |
|---|---|
| The attribute holes of one element share one read set, as in the rest of the view lowering | SC1b |
| Supported (AW9.3, example [`examples/dvui/rows`](../../examples/dvui/rows/Rows.boink)): a task that reads an `{#each}` item, its index or `selected`, in the view and in a `{:then}`/`{:catch}` part; the start binds the item from the call. The label scope of its default key is the paths the task reads (`/rows.q`), so a write of another field of the item does not call the key hole. A hole of a `{:then}` or `{:catch}` part is in the scope of what it reads (AW12): `{got}` (only the part value) in `/@part`, `{row.n}` in `/rows.n`, so a write of another field of the item does not call it; a hole that reads the index is in the index path's scope (`/rows#`, IX1), and one that reads the whole item stays in the list's scope (`/rows`). The other holes of the item, and its pending part, read their bound paths alone (AW13): `{row.n}` in the item is in `/rows.n`, so a write of `rows[].q` does not call it; a hole that reads the whole item (`{Str.inspect(row)}`) reads the list (`/rows`), so every write of the list or of an item calls it. The attribute holes of one element still share one set (row SC1b) | SC1b |
| Supported (AW6.3d, golden `tests/boink/target_dvui_await_comp` with script `comps.txt`, example [`examples/dvui/cards`](../../examples/dvui/cards/Cards.boink)): an `{#await}` in a component. Its task may read the component's state and props, the default key has both, and each use starts its own task, bound to its own state and props. A component's holes read the paths of its state under the use's write base (AW14b: relative scopes, `/@part` for a part value), a prop through the label scope of the use's place. A component's handler writes the paths of its own state, relative; the engine joins them to the use's write base, in its parts and branches too (AW14: `comps.txt`, a write of `n` in one use calls the 4 holes of that use; the keys stay, nothing starts) | - |
| Supported (IX1, example [`examples/dvui/index`](../../examples/dvui/index/Index.boink)): a hole that reads an item's index (`{i}`), in the item or in a part, reads the index path (`/rows#`), and the each gets the index mark (`boink_scope("# /rows#", ...)` around the stored mark): after a drop self, an edit statement (`rows.swap`, `rows.prepend`), a plain write that reorders (`rotate`, `flip`) or a shape write, the engine calls the index holes of the rows that moved and no other hole of theirs (`index.txt`: a drop self of row 0 of 4 calls the range key and 3 + 3 index holes, a swap 2 + 2). Before IX1 a drop self or an edit left `{i}` stale | - |
| An `{#each}` over a part value is read-only (AW6.4, golden `tests/boink/target_dvui_await_each`): a write to the item, `bind:`, `select=` and `ctx` in the item are the error `AWAIT EACH` | - |

## What a template cannot do on DVUI

| Item | Use instead |
|---|---|
| a status function (`Dvui.styled`) | the state props `hover:`, `pressed:`, `focused:`, `disabled:` with static values |
| a `Style` value (`Dvui.style(page)`) | the props one by one |
| `style:` | none: DVUI has no CSS property holes |
| a text with holes in a typed prop (`width="{w}px"`) | `width={Px(w)}`: the text form has no type check |
