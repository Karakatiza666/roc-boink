# Troubleshooting

The compiler messages below are copied from `roc check` runs on this checkout (`nightly-2026-11-15-f25da45`). The host messages are taken from `platforms/dvui/host/`, and their values (keys, counts) are examples.

- [Compile errors](#compile-errors)
  - [Typed props](#typed-props)
  - [`each` or `focus` and equality](#each-or-focus-and-equality)
  - [`{ url }` is a block, not a record](#-url--is-a-block-not-a-record)
  - [Warnings: `roc check` exits with code 2](#warnings-roc-check-exits-with-code-2)
- [Run-time problems](#run-time-problems)
  - [Law violations and broken promises](#law-violations-and-broken-promises)
  - [The layout changed](#the-layout-changed)
  - ["use each_computed"](#use-each_computed)
  - [A task does not run, or its writes do not show](#a-task-does-not-run-or-its-writes-do-not-show)
  - [Errors and crashes in tasks](#errors-and-crashes-in-tasks)
  - [The UI freezes](#the-ui-freezes)
  - [Leaks and the exit check (`BOINK_CHECK`)](#leaks-and-the-exit-check-boink_check)
- [Roc compiler bugs](#roc-compiler-bugs)
- [Build and environment](#build-and-environment)

## Compile errors

### Typed props

Each widget takes `List(Prop(s, Marker))`. A prop that only some widgets take requires a **capability** of the marker. A prop on the wrong widget fails `roc check` with an error that names both the capability and the widget:

```
── ✗ missing method ─────────────────────────────────────────────

A where clause requires the accepts_click method here, but the type being used
doesn't have that method.

view = Dvui.window([], [Dvui.label([Dvui.on_click(|m| { n: m.n + 1 })], [Dvui.text("x")])])
                                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The value's type, which does not have a method named accepts_click, is:

    Dvui.Label
```

**Fix:** put the prop on a widget that takes it. Here, a click goes on a `button` or a container (`row`, `column`, ...). A label is not clickable, because the host sends clicks only from buttons and containers.

| Capability | Props | Widgets |
|---|---|---|
| `box` | `width`, `height`, `min_*`/`max_*`, `pad*`, `radius`, `shadow`, `opacity`, `style`, `styled` | everything but `window` |
| `paint` | `bg`, `fg`, `border`, `hover`/`pressed`/`focused`/`disabled` | all |
| `children` | `gap`, `align`, `justify`, `equal` | `window`, containers |
| `click` | `on_click*`, `on_click_remove` | `button`, containers |
| `hover` | `on_hover` | containers |
| `font` | `font`, `font_size`, `weight`, `italic` | `window`, containers, `label`, `button`, inputs, `checkbox`, `select` |
| `text_flow` | `wrap`, `selectable` | `label` |
| `edit` | `value_of`, `placeholder`, `on_input*` | `text_input`, `text_area` |
| `submit` | `on_submit*`, `password` | `text_input` |
| `check` | `checked_of`, `on_toggle` | `checkbox` |
| `slide` | `number_of`, `step`, `on_slide` | `slider` |
| `pick` | `selected_of`, `on_pick` | `select` |
| `focus` | `disabled_of`, `tab_index`, `no_tab`, `autofocus`, `on_focus*` | `button`, inputs, `checkbox`, `slider`, `select` |
| `window` | `title*`, `size`, `min_size`, `font_face`, `theme*`, `on_close` | `window` |
| none | `id`, `class`, `tooltip*`, `align_self`, `anchor`, `on_with` | all |

Other cases from `tests/dvui/typing/`:

**A state prop that is not a color.** `hover`, `pressed`, `focused` and `disabled` take `bg`, `fg` and `border` only:

```
A where clause requires the accepts_box method here, but the type being used
doesn't have that method.

view = Dvui.window([], [Dvui.button([Dvui.hover(Dvui.radius(2))], [Dvui.text("x")])])
                                     ^^^^^^^^^^^^^^^^^^^^^^^^^^

The value's type, which does not have a method named accepts_box, is:

    Dvui.State
```

**One prop value on two widget kinds.** A `Prop` value is fixed to the first widget kind that uses it:

```
── ✗ type mismatch ──────────────────────────────────────────────

The first argument being passed to this function has the wrong type.

view = Dvui.window([], [Dvui.column([shared], [Dvui.button([shared], [])])])
                                                           ^^^^^^^^

This argument has the type:

    List(Prop(s, Dvui.Container))

But the function needs the first argument to be:

    List(Prop(s, Dvui.Button))
```

**Fix:** share a `Style` (`Dvui.style(card)` on both), or make the shared prop a function with a `where` clause: `log_click : Str -> Prop(Model, w) where [w.Dvui.Clickable]`.

**A misspelled theme role:**

```
This argument has the type:

    [Default, Rgb(U8, U8, U8), Rgba(U8, U8, U8, U8), Token([Primry])]

But the function needs the first argument to be:

    Color

Hint: Maybe Primry should be Primary?
```

A second error follows ("This accepts_paint call is on a value of type w, which never resolved to a concrete type"). It goes away with the first one.

**A role as a string** (the old `Token("primary")`):

```
This string literal is being used where a non-string type is needed.

view = Dvui.window([], [Dvui.column([Dvui.bg(Token("primary"))], [])])
                                                   ^^^^^^^^^

The type was determined to be:

    [Border, Control, ControlText, Custom(Str), Danger, DangerText, Focus,
    Primary, PrimaryStrong, PrimaryText, PrimaryWeak, Selection, Success, ...]
```

**Fix:** `Token(Primary)`. For an app's own color, use `Token(Custom("brand"))` together with `extra: [("brand", 0x2864dc)]` in the theme.

### `each` or `focus` and equality

`Dvui.each` and `Dvui.focus` compare parts with `==` (see [CONCEPTS.md](CONCEPTS.md#gates-hints-and-lists)). A part without `==` fails to compile:

```
── ✗ type does not support equality ─────────────────────────────

A where clause requires equality here, but the type being used doesn't support
equality.

view = Dvui.window([], [Dvui.each(rows_lens, |r| r.id, Dvui.text_of(|r| r.id))])
                        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The type is:

    { id: Str, on_pick: I64 -> I64 }

This record does not support equality because these fields have types that
don't support is_eq:

    on_pick: I64 -> I64
        Function equality is not supported.
```

`core.Remote` has no `==` either, so an item with a `Remote` field fails in the same way (`The type is: { data: Remote(Str, [Canceled]), id: Str }`). For the same reason, `m.hits == Loading` does not compile: `match` on it instead.

**Fix:** `Dvui.each_any` / `Dvui.focus_any` (no gate). Another fix is to keep the function or the `Remote` outside the item.

### `{ url }` is a block, not a record

```
── ✗ type mismatch ──────────────────────────────────────────────

The first argument being passed to this function has the wrong type.

r = io.request!({ url })
                ^^^^^^^

This argument has the type:

    Str

But request! needs the first argument to be:

    Io.Request
```

A single name in braces is a block that returns `url`. **Fix:** `{ url: url }`. Field punning works with two or more fields (`{ url, method: "PUT" }`).

### Warnings: `roc check` exits with code 2

`roc check` exits with code 2 when there are warnings and no errors, for example "unreachable code" after a `while Bool.True` loop that never ends, or "The name view is being redeclared" when a component namespace defines `view`. The build still works, but `tests/dvui/check.sh` and CI treat 2 as a failure. Remove the code after an endless loop (the loop's type is fine as the body's result), and give a component's view another name (`Stepper.ui`).

## Run-time problems

Run with the checks on to get these messages: `--boink-check` (or `BOINK_CHECK=1`) on any binary. Test scripts (`--boink-test`) have the checks on always.

### Law violations and broken promises

```
render law broken
  tree:   <column>...</column>
  render: <column>...</column>
```

The live tree differs from `View.render(view, model)`. Usually one of these lines comes first and names the cause (only the first of an update is printed):

```
broken promise: each keys: key "t3" is at items 2 and 5. The keys of an each must be unique among its items
```

Two items have the same key. Make keys unique (an id counter, not the title).

```
broken promise: gate: after the "click" write an each item or a focus part was == to its old value, so it was not refreshed, but <hole> changed from "0" to "-0" (0.0 vs -0.0? use each_any or focus_any there; or a lens that breaks the lens laws)
```

A gated `Dvui.each` or `Dvui.focus` skipped a part that `==` called equal. The part's text differs only in `0.0` against `-0.0`, or the lens breaks a law ([CONCEPTS.md](CONCEPTS.md#lens-laws)). Use `each_any` or `focus_any` there, or fix the lens.

```
broken promise: shape handler: the ... handler (a .keeps_items() hint) changed the item ... that stays in an each
```

A handler marked `.keeps_items()` changed a kept item. Remove the hint. (`.quiet()` changes nothing since the DVUI host has read and write sets, so there is no "quiet handler" line: an `on_select` that writes a list gives a "select handler" line. A wrong `.writes(...)` label gives a "read set" line.)

### The layout changed

Since the CSS layout became the default (CONCEPTS.md, "Layout"), a window may look slightly different from before. To compare, run the app once with `BOINK_LAYOUT=dvui` (the deprecated DVUI layout, for every window; `Dvui.layout(Dvui)` does the same for one window). It will be removed in a later release, so fix the view rather than pinning the old layout:

- **The children of an `equal` row are wider than their `width`.** `equal` is `flex: 1 1 0`: the slots are equal and the children fill them. To keep a child's own width inside its slot, wrap it: `Dvui.row([], [child])` is the slot, and the child keeps its width at the slot's start (`Dvui.row([Dvui.justify(Center)], [child])` centres it).
- **A child ignores `align(Stretch)`.** It has an explicit cross size (`height(Px(16))` in a row). Remove the size, or use `min_height`.
- **Grid cells are as wide as their column.** A label with a background now fills its cell. Use `justify(Center)` or `End` on the grid, or `justify-self: start` in CSS.
- **A test's `click_at`, `drag` or window input misses near a widget's left or top edge.** A widget's box no longer includes the gap before it (DVUI added the gap as a margin). Move the coordinate by the gap; `expect rects` goldens show the new boxes.
- **A Tailwind or CSS view.** Its items now stretch as in a browser (`align-items: normal`), and margins, `absolute`, insets, `flex-basis`, grid templates and percentages are laid out, so the check lines about them are gone.

### "use each_computed"

```
each: a Ctx item handler's item was lost: the list lens computes its list (a filter), use each_computed
```

The lens of a `Dvui.each_any` (or a `Lift.each`, `Html.each`) filters or sorts, and an effectful item handler ran (`on_click_run`, `on_*_with`, or a task node in the row, which starts through one). **Fix:** use `Dvui.each` (it keeps every item write in place) with `Lens.filtered` ([COOKBOOK.md](COOKBOOK.md#components-with-lenses-focus-each-filtered-lists)); on the web, `Html.each_computed`. `each_any` is only for a list that is stored in a field. A positional setter does not crash there: it silently reorders the hidden items.

### An image or font does not show

```
<image> src: no asset "logo" (add it with Desktop.add_assets! in init!)
<window> font_face: no asset "brand" (add it with Desktop.add_assets! in init!)
```

The view names an asset that the app did not hand to the platform. Images and fonts are compiled into the app (`import "assets/logo.png" as logo_png : List(U8)`, `Asset.from_bytes("logo", logo_png)`); the host never reads them from disk. Call `Desktop.add_assets!([logo, ...])` in `init!` with every asset the view uses. `"..." is not a font` means the bytes of a `font_face` asset are not a TrueType/OpenType font.

### A task does not run, or its writes do not show

- **Is its node mounted?** A `Dvui.task` inside a hidden `show`, an inactive `switch` branch or a removed item does not run. In a test, `expect tasks "name key"` (script) or `TestHost.tasks(h)` (expect) lists the mounted task nodes.
- **Was it canceled?** After a cancel, writes are dropped without an error. Run with `--boink-trace` (or a test script) to see `cancel (node gone)`, `write dropped (canceled)` and `end (canceled)`. A frequent cause: the task's own write hides its `show` or changes its `task_of` key (R7). That is intended when it is the last write.
- **`TestHost` runs no task**, and `Io.scripted` drops writes. Use `--boink-test` with `sim` to run tasks ([TESTING.md](TESTING.md)).
- **A handler cannot wait.** `WebSocket.receive!` outside a task crashes with `WebSocket.receive! waits: call it in a task` (and `WebSocket.connect! waits: call it in a task`).
- **A request goes nowhere in a test.** In `sim`, a request with no `route` line gets a network error.

### Errors and crashes in tasks

```
task failed [chat socket > typing alice]: HttpErr(Timeout)
```

A task returned an `Err` other than `Canceled`. The path is the task's names and keys; a task node inside an element with a `Dvui.id` starts with it (`[#search load roc]`). The app runs on. Put errors that the user should see into the model: `Dvui.task_or(name, task!, on_err)` does it for a task node (`on_err` gets the error and writes it, nothing is printed).

**Where these lines go.** An app started from a launcher has no visible standard error, so the host also appends every such line (task failures, crashes, the watchdog, busy tasks, fatal errors) with its time to `$XDG_STATE_HOME/<app>/log` (default `~/.local/state/<app>/log`; `<app>` is the executable's name or `BOINK_APP_NAME`). Over 1 MiB it moves to `log.1` at the next start. `BOINK_LOG=0` turns it off; test runs (`--boink-test`, `--script`, `--input`) write none. On a fatal error the host writes `crash-<ms>.txt` next to the log: the message, the last 50 host events (task starts, waits, writes, ends) and the live tasks with their paths, and says where on standard error. Attach both to a bug report.

```
[host] task crashed: <message> (live allocations N)
```

A `crash` or a stack overflow in a task. The task tree up to its root is abandoned, its defers apply, and the app runs on (R14). A crashed `task` node does not restart. A crash in a handler, a hole or a defer ends the app.

### The UI freezes

- A long pure computation in a task blocks the one Roc thread. Put `io.yield!()?` in its loop: the frame renders, and the loop goes on (R13).
- A loop around `io.when!` whose own write keeps its condition true runs once per frame (R10). It does not freeze the UI, but it does burn CPU. Make the condition false after the write (as `slots!` does by promoting a `Queued` row).
- A canceled task that keeps running for 100 ms, or waits 100 more times, is abandoned by the watchdog (`watchdog: runs without a wait`).
- A loop that calls nothing (`while True { ... }` with no `io.` call in it) cannot be stopped at a host call. Run with `--boink-check`: after 5 s without a host call the task is abandoned as a crash, `task crashed [path]: ran 5 s without a host call (a pure loop; the --boink-check stop)`, and the app goes on. Without the flag the app stays frozen (the stop is a timer signal, kept to check runs).
- To see where the time goes, `--boink-trace=trace.json` and open the file in [Perfetto](https://ui.perfetto.dev): one track per task, its waits as spans.

### Leaks and the exit check (`BOINK_CHECK`)

With `--boink-check` or `BOINK_CHECK=1`, the app prints one line on standard error when it exits:

```
[host] exit check: code 0, live 0, tasks 0, tree nodes 0, threads 1, fds 5 (start 5); 12 tasks started, 9 completions applied, 3 stale dropped, 0 misused
```

(The window build prints frames, wakeups and check failures in place of threads and fds.) If live Roc allocations, tasks or tree nodes are left, or a completion was misused, it prints `[host] exit check FAILED` and exits with code **70**.

- `live N (abandoned tasks leak)`: a task crashed or the watchdog abandoned it. Its heap is not reclaimed, and the check allows this. Fix the crash or the endless canceled loop.
- `live N` with no abandoned tasks: a platform or host bug. Please report it with the test script that shows it.
- `tasks left`: a task outlived its owner. That should never happen (R6): report it.

## Roc compiler bugs

This repo pins one nightly. Use `tools/roc/roc` (`scripts/fetch-tools.sh` downloads it). Other nightlies hit the bugs in [docs/gpu/roc-compiler-bugs.md](../gpu/roc-compiler-bugs.md):

| Symptom | When | Workaround |
|---|---|---|
| `Segmentation fault (SIGSEGV) in the Roc compiler.` with `lir_gen` or `lambda_solve`, at `--opt=speed` | `Task.all!`/`race!` over lists of different closures (bug 1, 3), on nightly a520eed | Use the pinned f25da45. `Task.spawn!` already erases its child |
| "hit a runtime error" at run time | `List.map` that **calls** a list of capturing closures (`fs.map(\|f\| f(x))`, bug 2), on a520eed | Call them with `for` or `List.fold`. Building the closures with `map` is fine |
| SIGTRAP (exit code 133), no output | a local closure that captures a `Model` parameter and calls an opaque type's method (bug 4), on a520eed | Use the pinned nightly, or move the closure to the top level |
| `roc check` SIGSEGV in `boxy_lowering`, no diagnostic | an alias and a nominal type with the **same name** (`Explorer : {..}` and `Explorer := [].{..}`) used by a top-level constant (bug 8, also on f25da45) | Do not reuse a type name |
| `roc check` SIGSEGV, "no work recorded" | compile-time evaluation of a deep recursion with big frames (bug 6) | Do not compute big recursive constants at the top level |
| A crash in about half of the builds | the default worker count | `-j1` makes every known bug deterministic; `tests/dvui/check.sh` builds with `-j1` |
| `roc test` crashes in `monotype` ("guarded list invalidated") | `expect Style.new == {}` (a nominal record with `??` defaults compared with a record literal) | Compare two built styles |

`scripts/nightly-compat.sh NIGHTLY` tests a newer nightly against the repro files.

## Build and environment

- **`dvui-run needs DVUI: pass -Ddvui`**: the window build needs `-Ddvui`. `dvui-test` works without it (headless host).
- **"failed to start filesystem watching" / `inotify_init1 failed`**: `roc run` (`roc file.roc`) watches source files, and your user's inotify instances are used up by other processes (editors, leftover `roc` runs). Use `roc build` and run the binary, or `zig build dvui-run`, which does not watch. Or close the processes that hold the instances (`ls -l /proc/*/fd 2>/dev/null | grep -c inotify`), or raise `fs.inotify.max_user_instances`.
- **Wayland: the title bar looks different from other apps.** On GNOME (and Weston) the compositor draws no title bars, so the host draws its own, in the app's theme. KDE, sway and other compositors that offer server-side decorations draw theirs. The log line (`BOINK_CHECK=1`) says which: `video wayland (decorations: app|server|libdecor)`. `BOINK_DECOR=app|server|libdecor|none` forces one; `BOINK_VIDEO=x11` runs the app through XWayland, with the window manager's title bar.
- **Wayland: no title bar at all**: the compositor offers server-side decorations but then asked the app to draw them itself. Set `BOINK_DECOR=app`.
- **Wayland with `BOINK_DECOR=libdecor`: the app aborts with `GLib-GIO-ERROR ... 'antialiasing'` (exit code 134)**: GTK found GSettings schemas that do not match the system's GTK. The usual cause is a terminal of the VS Code snap: it exports its own `GSETTINGS_SCHEMA_DIR` and `XDG_DATA_DIRS`. Any GTK 3 app started from there aborts the same way. The host restores the variables the snap saved (`*_VSCODE_SNAP_ORIG`) before it loads libdecor. If you still see the error, unset `GSETTINGS_SCHEMA_DIR` and check `XDG_DATA_DIRS`, or don't set `BOINK_DECOR`.
- **Wayland: the window cannot be maximized by a double click on the title bar**: the host's title bar cannot detect it (SDL turns the press into a window move). Use the maximize button, or right-click the bar for the compositor's window menu.
- **HTTPS to a self-signed server**: `BOINK_CA_FILE=cert.pem` adds a PEM file to the system CA bundle (a relative path is taken from the working directory at the start). A file that cannot be read prints `[host] BOINK_CA_FILE=...: cannot read ...` at the start, and TLS connections then fail with `CertificateBundleLoadFailure`.
- **`File.pick_open!` gives `FileIo("no file chooser ...")`**: in a window the chooser is the desktop portal (or `zenity` when there is no portal); install `xdg-desktop-portal` and a backend (GTK, GNOME or KDE), or `zenity`. Headless (`--boink-run`, tests) there is no chooser: set `BOINK_CHOOSER=/a/path` (or `dismiss`).
- **`Desktop.open!` or `notify!` gives `OpenFailed`**: they run `xdg-open` and `notify-send` (`xdg-utils`, `libnotify-bin`). `OpenFailed("exit code N")` is the program's exit code.
- **The window is slow to show changes from a task**: it should not be, because a write from a task draws in the same loop turn. Run with `BOINK_TRACE_LOOP=1` (each turn and wait) or `BOINK_LOG_DISPATCH=1` (each event record) and report it.
