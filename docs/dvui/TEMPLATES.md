# Templates on DVUI

A DVUI app can write its view as a `.boink` template in place of `Dvui.roc` calls. boink compiles the template to a Roc module with a `view : View(Model)`, and an op list `ops`, which the DVUI platform draws from, as the web, Blitz and macOS platforms do. The examples are in `examples/dvui/` (`counter`, `todos`, `fade`); the CI step `dvui-tpl` builds the three and runs their scripts. The design is `docs/TEMPLATE_TARGETS.md` (step T8) and `docs/BOINK_SCHEMA.md` sections 17 and 18.

## The app

| File | Content |
|---|---|
| `app.roc` | the header `app [Model, main]` with the platform line `pf: platform ".../platforms/dvui/main.roc"` and the package aliases `core` and `dvui`; `view = Counter.view`, `ops = Counter.ops` and `main = App.{ init!, view, ops }`; boink adds `ops` to its copy of an app that does not name it |
| `Counter.boink` | `<script lang="roc">` (the `Model` type, helpers and `init!`), then the markup |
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
| attribute | a prop of the host (`pad`, `gap`, `font_size`, ...). `title` only on `<window>`, `<expander>` and `<menu>`, which show it | `UNKNOWN ATTRIBUTE` |
| `on<event>` | `onclick`, `oninput`, `onchange`, `onsubmit`, ... | `UNKNOWN EVENT` |
| static word | `align="center"`, `weight="700"`, `wrap="words"`, `axis="y"`: one of the words of the prop | `UNKNOWN VALUE` |
| static numbers | `pad="8"` (all sides) or `pad="8 4 8 4"` (left, top, right, bottom; not the order of CSS) | `UNKNOWN VALUE` |
| typed value | `width={Fill}`, `pad={Xy(8, 4)}`, `fg={Token(TextMuted)}`, `gap={8}`, `wrap={Words}`, `cursor={Pointer}`: the value goes through the encoder of the prop (`Style.size_wire`, `Style.wrap_wire`, `Color.to_wire`, `U32.to_str`; the list is `packages/dvui/boink.zon`, `typed`) | a `roc check` type mismatch at the `.boink` line |
| `xs = xs.swap(i, j)`, `append`, `prepend`, `drop_at`, ... in a handler | an edit statement (docs/BOINK_WRITES.md 3.4): the handler reports each edit (`Ctx.edit!`), the platform passes it to the engine (`Host.edit!`), and the each moves, mounts or frees its items with no keys call. Example: examples/dvui/swap, also with item awaits (SW1: before it the platform dropped the reports, so the list kept its old items and the check reported "a key of an each changed"). The `swap` steps of examples/dvui/rows and of the golden tests/boink/target_dvui_await_item call no hole (SW1b; before SW1b they used a named function, a plain write of the list, and called the holes in the list's scope) | as on the other targets |
| `bind:value={p}` | `text_input`, `text_area`, `code_editor` (`Str`, the input event); `slider` (`F64`, the change event) | `BIND` on another element: the message names the elements |
| `bind:selection={p}` | `code_editor` (`Editor.Selection`) | the same |
| `bind:checked={p}` | `checkbox`, `toggle` (`Bool`) | the same |
| `bind:selected={p}` | `select`, `radio_group`, `tabs` (`Str`, the key) | the same |
| `class="..."`, `class:name={cond}` | the classes of the host's stylesheet | - |
| `{#each xs as x (x.id) lazy}`, `lazy={{ initial: 30, overscan: 2 }}`, `onrange={\|r\| shown = r}` | a lazy list (docs/TEMPLATES_DESIGN.md 5.13): the engine mounts only the rows at places `[start, end)` of the list, and the row that holds the focus. The each is in a `scroll`, or in the only `column` or `row` of a `scroll`. The host (`cull.zig`) walks the mounted rows, measures them, sizes the space before and after them from the length of the list and the mean row height, and asks the engine for the rows that come into view, with `overscan` places on each side. A scroll writes no model and calls no handler of a row. The first row in view stays in its place when rows come or go above it. `onrange` gets the places in view, once for each frame in which they changed. For an empty list it gets `start`, `end` and `len` of 0. `ctx.scroll_to!(selector, Key(k) or Index(i), Start or Center or End or Nearest)` sets the offset of the list at or in the first element that `selector` names. On the headless host (no layout) the first `initial` rows are mounted. Example: examples/dvui/lazy. `Dvui.each_lazy` is the same in Roc | `LAZY PLACE`: the parent is not a `scroll`, `column` or `row`, or the `column` or `row` is not the only child of a `scroll`; `LAZY OPTION`, `EACH` as on the other targets |
| `{#each xs as x (x.id) lazy}` | a lazy list (docs/TEMPLATES_DESIGN.md 5.13): the walk of the `scroll` draws only the rows in view and sizes the leading and trailing space from the length and the mean row height. `lazy={{ initial: 100 }}` sets the rows that are mounted before the first frame (50 by default); `onrange={\|r\| shown = r}` gets the rows in view. The same template on web and macOS mounts only the rows in view too. | `LAZY PLACE`: the parent is not a `scroll`, `column` or `row`, or the `column` or `row` is not the only child of a `scroll` |
| `{#each users as (id, u), i (id)}`, `{#each tags as t (t)}`, `{#each 0..<n as k (k)}` | an each over any value with `iter` (docs/TEMPLATES_DESIGN.md 5.12a, GUIDE "Lists of any value"), with tuple and record patterns. Read-only: the DVUI view reads an item by making the list from the source, O(n) for each item read, so it is fine up to a few hundred items; a List field with a plain item name keeps its O(1) reads and its writable items. The same template on web, Blitz and macOS reads the same way | `EACH WRITE` (a write to an item or a name of a pattern, `bind:`, `drop`, `select=`), `EACH PATTERN` (a pattern that can fail), `WINDOW` as on the other targets |

A typed value needs the package alias `dvui` in `app.roc`: the generated module imports `dvui.Style` and `dvui.Color`.

## A code editor

`<code_editor>` shows a text in a font of fixed width with line numbers, and does not wrap lines. The app holds the text, the selection, the colours, the marks and the steps of undo, with the types of core `Editor`:

```html
<script lang="roc">
import core.Ctx
import core.Editor

Model : { text : Str, history : Editor.History, selection : Editor.Selection }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "", history: Editor.History.new({}), selection: { anchor: 0, caret: 0 } }

undo : Model -> Model
undo = |m| match m.history.undo(m.text) {
	Ok(u) => { text: u.text, history: u.history, selection: u.selection }
	Err(NothingToUndo) => m
}
</script>

<window title="Notes">
	<code_editor height="fill" indent={Spaces(4)}
		bind:value={text} bind:selection={selection}
		onedit={|e| history = history.push(e)} />
	<button onclick={|_| model = undo(model)}>Undo</button>
</window>
```

| Attribute | Type | Meaning |
|---|---|---|
| `bind:value` | `Str` | The text. An edit that the app does not take is undone in the editor. |
| `onedit={\|e\| ...}` | `Editor.Edit` | One edit: `added` in place of `removed`, at the byte `at`. With `bind:value`, the text has the edit when this handler runs. |
| `bind:selection`, `onselect` | `Editor.Selection` | `anchor` and `caret`. The editor scrolls to a caret that the app moves. |
| `spans` | `List(Editor.Span)` | Colours by meaning (`Keyword`, `String`, ...), in the order of the text. |
| `marks` | `List(Editor.Mark)` | A line under a part of the text, a dot at its line number, and a message under the pointer. |
| `indent` | `Editor.Indent` | What Tab inserts: `Tabs` (the default) or `Spaces(n)`. |

- All places are offsets in UTF-8 bytes. An offset in the middle of a character means the start of that character, and one past the end means the end.
- The editor moves the spans and marks along with each edit until the app gives new ones.
- Tab indents the lines of the selection, and Shift+Tab moves them back. Escape, then Tab, moves the focus out of the editor.
- The host does not undo by itself. Bind Ctrl+Z to `History.undo`, as with the button above.
- boink adds `editor: {}` to the app when a template has a `<code_editor>`. An app that calls `Dvui.code_editor` and is built without boink writes the field in `main = App.{ ... }`. An app without the field does not contain the editor.
- Other targets have no `<code_editor>`. In HTML, use `<textarea wrap="off">`. `Editor.change(old, new)` gives the edit for `History.push`.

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
| `Dvui.table([Dvui.on_sort(f)], lens, key, cols)` | `<table col_sizes="fit fill" onsort={\|e\| rows = sorted(rows, e)}>` with a `<table_head>` of `<th>`, then the `<tr>` rows in a `<column>` in a `<scroll>`. `e` is a `Dvui.SortEvent`: `column` (from 0) and `direction` (`Asc` or `Desc`). Lesson: tutorial `dvui/06-tables` |
| `Dvui.canvas([...], \|m\| shapes(m))` | `<canvas shapes={Dvui.shapes_wire(shapes(model))} />` |
| `Dvui.scroll(Vertical, [...], [...])` | `<scroll axis="y">...</scroll>` (or `axis={Vertical}`, a hole) |
| `Dvui.style(Style.new.pad(16).gap(8).bg(Token(Surface)))` | `pad="16" gap="8" bg="@surface"` |
| `Dvui.styled(\|st\| ... if st.hovered Token(PrimaryWeak) ...)` | `hover:bg="@primary_weak"` (the prefixes `hover:`, `pressed:`, `focused:`, `disabled:`) |
| `Dvui.theme_of(\|m\| if m.dark Theme.dark else Theme.light)` | `theme={(if dark Theme.dark else Theme.light).to_wire()}` |

## Hole calls

The DVUI platform draws a template from the module's op list (`ops`), in a release build as in a dev build. The read and write sets are the masks of the op list, as on the web and Blitz (`docs/BOINK_WRITES.md` 3.1): a write runs only the holes that read a field it wrote, and an edit statement (`rows = rows.map(...)`, `swap`) refreshes the named items. `boink explain` shows the read set of each hole and the write set of each handler. An app with no template (`Dvui.roc` only) has no `ops`: the platform lowers its `view` at run time.

`<boink:media feature="prefers-color-scheme">` (or `"prefers-reduced-motion"`) is a subscription, as `Dvui.on_scheme` and `Dvui.on_reduced_motion`: `on={|v| ...}` gets `"dark"` or `"light"`, `"reduce"` or `"no-preference"`, at the mount and on each change. `<boink:frame>` is a subscription, as `Dvui.on_frame`: `on={|t| ...}` gets the frame time in ms (an `F64`) on each frame while it is mounted; put it in `{#if v.moving()}`.

Hole calls per step, from the scripts (the `Dvui.roc` numbers are from `tests/dvui/scripts/counter_dvui.scm` and `todos.scm`):

| App, step | `Dvui.roc` | Template |
|---|---|---|
| counter, mount | 1 | 1 |
| counter, a click | 1 | 1 |
| todos, mount | 5 | 5 |
| todos, typing (5 times) | 1 | 1 |
| todos, Enter adds an item (4 times) | 7 | 7 |
| todos, Enter with an empty title (1 time) | 5 | 5 |
| todos, toggle an item (3 times) | 6 | 3 |
| todos, remove an item (4 times) | 4 | 3 |
| todos, the theme button (2 times) | 2 | 1 |
| counter, the whole script (6 events) | 6 | 6 |
| todos, the whole script (19 events) | 76 | 61 |

Rules that follow from this:

| Rule | Why |
|---|---|
| A helper can take the model or a field: `left : Model -> U64` and `{left(model)}`, or `left : List(Todo) -> U64` and `{left(todos)}`. Give it a type annotation | boink reads what a function of `<script>` uses of its parameter: both read `todos.done`, so the hole runs only after a write of it. With no annotation, `todos.keep_if(...)` in it reads all of `todos`. A function of the template's own `<script public>` is followed too, called as `{left(model)}` or `{T.left(model)}` (`T` is the module name). boink does not follow a function of another module: give it the field it reads, `{Todos.left(todos)}` reads `todos`, while `{Todos.left(model)}` reads all |
| Write a constant as a static value (`width="fill"`, `pad="8 4 8 4"`), not in braces (`width={Fill}`) | a value in braces is a hole |
| Use braces for a value that reads the model (`width={if wide Fill else Px(320)}`) | the encoder types it; this is the reason for a typed prop |

## `{#await}` on DVUI (AW6.1a)

`{#await}` works in a DVUI template as on the web (rules: [docs/TEMPLATES_DESIGN.md](../TEMPLATES_DESIGN.md#43-blocks-and-directives) 4.3). The DVUI host starts the task, cancels it on a new key, and settles the part (`settled_await_checked` in `platforms/dvui/main.roc`). Golden: `tests/boink/target_dvui_await` (script `loads.txt`); item tasks: `tests/boink/target_dvui_await_item` (script `items.txt`, AW9.3); in a component: `tests/boink/target_dvui_await_comp` (script `comps.txt`, AW6.3d). Example: `examples/dvui/search` (script `search.txt`, step AW6.1b: the hole calls of each step, a canceled slow task, a `{:catch}` part, the short form, `Ctx` handlers in a pending and a settled part, an await in an `{#if}`); item tasks: [`examples/dvui/rows`](../../examples/dvui/rows/Rows.boink) (script `rows.txt`, AW9.3: each row's task and the nested task in its `{:then}` part bound to their own row, a field the task does not read calls only its labels and starts nothing, a reorder starts nothing, a write of `q` restarts that row's task then its nested task, a drop cancels a running outer and nested task with no stale settle); in a component: [`examples/dvui/cards`](../../examples/dvui/cards/Cards.boink) (script `cards.txt`, AW6.3d: each use's task bound to its own state and prop, a `{:catch}` part's handler restarts its use only, a prop every use reads restarts all, a drop cancels).

| Part | Rule |
|---|---|
| The await | only a write of a field that the key reads calls the key hole; a key that reads nothing (the short form, a constant `key=`) is called by no write |
| The await of an item task (AW9.3) | the default key has the item paths the task reads (`rows.q`), so a write of another field of the item (`rows[].n`) does not call the key hole |
| A settled part | a hole that reads only part values is not called by a write |
| A `Ctx` handler | its replies and tasks write all (in the pending part too): every live hole is called (`search.txt`) |

| Supported | Note |
|---|---|
| A task that reads an `{#each}` item, its index or `selected`, in the view and in a `{:then}`/`{:catch}` part (example [`examples/dvui/rows`](../../examples/dvui/rows/Rows.boink)) | the start binds the item from the call |
| An `{#await}` in a component (example [`examples/dvui/cards`](../../examples/dvui/cards/Cards.boink)) | each use starts its own task, bound to its own state and props |
| A hole that reads an item's index (`{i}`), in the item or in a part (example [`examples/dvui/index`](../../examples/dvui/index/Index.boink)) | after a reorder or a drop, the index holes of the rows that moved run |

An `{#each}` over a part value is read-only: a write to the item, `bind:`, `select=` and `ctx` in the item are the error `AWAIT EACH`.

## Routes, forms, keys and subscriptions

| In the template | What it does | Guide |
|---|---|---|
| `routes/` next to `app.roc` | pages, layouts, guards, a typed `Route` and `Router.push!`; see "Routes" in [README.md](README.md#routes) | [Routing](../GUIDE.md#routes-in-a-dvui-window) |
| `<boink:title>` | the title of the window | [Search, title, deep links](../GUIDE.md#search-title-deep-links) |
| `<boink:leave when={...}>` | holds a navigation of the router, and asks "Discard unsaved changes?" at a close of the main window | [Holding a leave](../GUIDE.md#holding-a-leave-boinkleave) |
| `<form>`, `bind:` into a `Form`, `<button submit>` | form wiring: touch, edit, the error border, focus on the first invalid field, `maxlength`. Example `examples/dvui/form` | [Forms](../GUIDE.md#forms) |
| `<menu_item accel="Ctrl+N">` | a key hint drawn at the end of the item. It is only text: add a `<boink:key event="shortcut">` for the key | - |
| `<boink:key event="keydown">`, `event="shortcut" keys="ctrl+s"` | keys that no widget took, and shortcuts. Example `examples/dvui/keys` | [Keys on DVUI](../GUIDE.md#keys-on-dvui) |
| `<boink:media feature="prefers-color-scheme">`, `"prefers-reduced-motion"` | the system settings, at the mount and on each change | [Reduced motion](../GUIDE.md#reduced-motion-always) |
| `<boink:frame>` | each frame while mounted, with the time in ms; drives `core.Timeline` | [A time line in the model](../GUIDE.md#a-time-line-in-the-model) |
| `<boink:window event="...">` | the window events `files`, `scheme`, `focus`, `appearance`, `quit` | - |

## What a template cannot do on DVUI

| Item | Use instead |
|---|---|
| a status function (`Dvui.styled`) | the state props `hover:`, `pressed:`, `focused:`, `disabled:` with static values |
| a `Style` value (`Dvui.style(page)`) | the props one by one |
| `style:` | none: DVUI has no CSS property holes |
| `<a href>` | a button with `Router.push!` |
| a text with holes in a typed prop (`width="{w}px"`) | `width={Px(w)}`: the text form has no type check |
