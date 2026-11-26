# Templates on DVUI

A DVUI app can write its view as a `.boink` template in place of `Dvui.roc` calls. boink compiles the template to a Roc module with a `view : View(Model)`, and the DVUI platform lowers that view as it lowers a `Dvui.roc` view. The examples are in `examples/dvui_tpl/` (`counter`, `todos`); the CI step `dvui-tpl` builds them and runs their scripts. The design is `docs/TEMPLATE_TARGETS.md` (step T8) and `docs/BOINK_SCHEMA.md` sections 17 and 18.

## The app

| File | Content |
|---|---|
| `app.roc` | the platform line `pf: platform ".../platforms/dvui/main.roc"`, the package aliases `core` and `dvui`, and `view = Counter.view` |
| `Counter.boink` | `<script lang="roc">` (the `Model` type and helpers), `<script module lang="roc">` (`init!`), then the markup |
| `counter.txt` | a test script (the format of [TESTING.md](TESTING.md)) |

The platform line selects the DVUI schema (`packages/dvui/boink.zon`). `--target=dvui` does the same for a file with no `app.roc` near it.

| Command | What it does |
|---|---|
| `zig-out/bin/boink build --roc=tools/roc/roc --target=x64glibc --opt=speed --output=app.a examples/dvui_tpl/counter/app.roc` | compiles the templates into a staged copy (`.boink/`, ignored by git), runs `roc build` and maps roc's errors to the `.boink` lines |
| `zig-out/bin/boink check --roc=tools/roc/roc examples/dvui_tpl/counter/app.roc` | the same with `roc check` |
| `zig-out/bin/boink gen examples/dvui_tpl/counter` | writes `Counter.roc` next to the template (for a reader or for `zig build dvui-test -Dapp=...`) |
| `zig build dvui-tpl` | builds both examples with boink and runs their scripts on the headless host |

## The vocabulary

The DVUI schema is closed. A name that is not in it is a boink error at its `.boink` line, with a hint.

| In the template | Rule | Error |
|---|---|---|
| element | a tag of the DVUI host: `window`, `row`, `column`, `text_input`, `checkbox`, ... (`_` is a tag character) | `UNKNOWN ELEMENT` |
| attribute | a prop of the host (`pad`, `gap`, `font_size`, ...) | `UNKNOWN ATTRIBUTE` |
| `on<event>` | `onclick`, `oninput`, `onchange`, `onsubmit`, ... | `UNKNOWN EVENT` |
| static word | `align="center"`, `weight="700"`, `wrap="words"`, `axis="y"`: one of the words of the prop | `UNKNOWN VALUE` |
| typed value | `width={Fill}`, `pad={Xy(8, 4)}`, `fg={Token(TextMuted)}`, `gap={8}`, `wrap={Words}`, `cursor={Pointer}`: the value goes through the encoder of the prop (`Style.size_wire`, `Style.wrap_wire`, `Color.to_wire`, `U32.to_str`; the list is `packages/dvui/boink.zon`, `typed`) | a `roc check` type mismatch at the `.boink` line |
| `bind:value={p}` | `text_input`, `text_area` (`Str`, the input event); `slider` (`F64`, the change event) | `BIND` on another element: the message names the elements |
| `bind:checked={p}` | `checkbox`, `toggle` (`Bool`) | the same |
| `bind:selected={p}` | `select`, `radio_group`, `tabs` (`Str`, the key) | the same |
| `class="..."`, `class:name={cond}` | the classes of the host's stylesheet | - |

A typed value needs the package alias `dvui` in `app.roc`: the generated module imports `dvui.Style` and `dvui.Color`.

## From `Dvui.roc` to a template

| `Dvui.roc` | Template |
|---|---|
| `Dvui.row([Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)], [...])` | `<row pad="16" gap="8" align="center">...</row>` |
| `Dvui.label([...], [Dvui.text_of(\|m\| m.count.to_str())])` | `<label>{count}</label>` |
| `Dvui.on_click(\|m\| { count: m.count + 1 })` | `onclick={count = count + 1}` |
| `Dvui.value_of(\|m\| m.draft)` and `Dvui.on_input(\|v, m\| { ..m, draft: v })` | `bind:value={draft}` |
| `Dvui.checked_of(\|t\| t.done)` and `Dvui.on_toggle(\|b, t\| { ..t, done: b })` | `bind:checked={todo.done}` |
| `Dvui.on_submit(\|_, m\| add(m)).keeps_items()` | `onsubmit\|shape={model = add(model)}` |
| `Dvui.each(todos_lens, \|t\| t.id, item)` | `{#each todos as todo (todo.id)} ... {/each}` |
| `Dvui.on_click_remove({})` in an item | `onclick={drop(todo)}` |
| `Dvui.title_of(\|m\| "Todos (${left(m).to_str()})")` | `title="Todos ({left(model)})"` |
| `Dvui.scroll(Vertical, [...], [...])` | `<scroll axis="y">...</scroll>` (or `axis={Vertical}`, a hole) |
| `Dvui.style(Style.new.pad(16).gap(8).bg(Token(Surface)))` | `pad="16" gap="8" bg="@surface"` |
| `Dvui.styled(\|st\| ... if st.hovered Token(PrimaryWeak) ...)` | `hover:bg="@primary_weak"` (the prefixes `hover:`, `pressed:`, `focused:`, `disabled:`) |
| `Dvui.theme_of(\|m\| if m.dark Theme.dark else Theme.light)` | `theme={(if dark Theme.dark else Theme.light).to_wire()}` |

## Hole calls

The DVUI platform lowers the template's `view` (`Template.lower_checked`). That view has no labels, so each hole of the template reads "all": a write runs every hole outside the lists, and the keys hole of each list. A `Dvui.roc` app puts labels on its parts with `Dvui.scope` and `.writes`; a template cannot do that on DVUI today. The web and desktop platforms build a template from its `ops`, where boink writes the labels itself (`docs/BOINK_WRITES.md`); DVUI does not take `ops` (decision D7 of `docs/TEMPLATE_TARGETS.md`).

Hole calls per step, from the scripts (the `Dvui.roc` numbers are from `tests/dvui/scripts/counter.txt` and `todos.txt`):

| App, step | `Dvui.roc` | Template | Why the template has more |
|---|---|---|---|
| counter, mount | 1 | 1 | - |
| counter, a click | 1 | 1 | the counter has one hole |
| todos, mount | 5 | 5 | - |
| todos, typing (no items) | 1 | 5 | the title, theme, value and footer holes and the keys hole run; with n items also 2 n item holes (11 with 3 items) |
| todos, Enter adds an item (`\|shape`) | 7 | 7 | the same parts run; the kept items are not refreshed in both |
| todos, toggle an item | 6 | 7 | the value hole runs too |
| todos, remove an item | 4 | 5 | the value hole runs too |
| todos, the theme button (2 items) | 2 | 9 | every hole runs, and the holes of the 2 items |
| counter, the whole script (6 events) | 6 | 6 | - |
| todos, the whole script (19 events) | 76 | 131 | +72 % |

Rules that follow from this:

| Rule | Why |
|---|---|
| Write a constant as a static value (`width="fill"`, `pad="8 4 8 4"`), not in braces (`width={Fill}`) | a value in braces is a hole; a hole with no labels runs on every write |
| Keep the work of a hole small (`left(model)` walks the list on each write) | it runs on every write, also when typing |
| Use braces for a value that reads the model (`width={if wide Fill else Px(320)}`) | the encoder types it; this is the reason for a typed prop |

## What a template cannot do on DVUI

| Item | Use instead |
|---|---|
| labels and write sets (`Dvui.scope`, `.writes`) | a `Dvui.roc` view, where the hole calls count |
| a status function (`Dvui.styled`) | the state props `hover:`, `pressed:`, `focused:`, `disabled:` with static values |
| a `Style` value (`Dvui.style(page)`) | the props one by one |
| `in:`, `out:`, `transition:`, `animate:` | none: the DVUI host reports each as an unknown prop (`docs/BOINK_SCHEMA.md` 17.7) |
| `style:` | none: DVUI has no CSS property holes |
| a text with holes in a typed prop (`width="{w}px"`) | `width={Px(w)}`: the text form has no type check |
