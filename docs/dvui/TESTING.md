# Testing a desktop app

Every app built on the desktop platform (`platforms/dvui`) can test itself. The test runner is
part of the platform's host, so `roc build` links it into your app. There is no test binary, no test
framework and nothing to add to your app header. A test is a text file next to your app:

```
examples/dvui/search_l3/search.roc          the app
examples/dvui/search_l3/search.test.txt     its test
```

Run it in one of two ways:

```sh
# Build the app and run the test (from the repo root).
zig build dvui-test -Dapp=examples/dvui/search_l3/search.roc -Dscript=examples/dvui/search_l3/search.test.txt

# The same, plus more runner flags after `--`.
zig build dvui-test -Dapp=examples/dvui/search_l3/search.roc -Dscript=examples/dvui/search_l3/search.test.txt -- --boink-seeds 0..20

# Once built, the binary is in zig-out/dvui/<app>. Run it directly:
zig-out/dvui/search --boink-test examples/dvui/search_l3/search.test.txt --boink-seeds 0..20
```

Add `-Ddvui` to build the window host (DVUI on SDL3). That build can also run window tests, which
open a real window. Without `-Ddvui` you get the headless host: it builds in seconds and fetches
nothing, and it runs every test that has no window step.

The exit code is 0 when every step of every file passed, 1 when one failed, and 2 for a usage error
(an unknown flag, or a file that cannot be read).

## 1. A worked example: the search box

`examples/dvui/search_l3/search.roc` searches as you type. 250 ms after the last key it sends
`GET <api>/?q=<query>`. A new key cancels the old task, whether it is still in its sleep (that is the
debounce) or already in its request. A canceled task cannot write, so a stale response never lands.
The second input does the same with `ctx.latest!` and a "Stop" button.

This is its test, `examples/dvui/search_l3/search.test.txt`:

```
args "http://a.test"
sim
route GET http://a.test/?q=ro 200 "roc\nrocket" 40
route GET http://a.test/?q=roc 200 "roc-lang" 120
route GET http://a.test/?q=x 503 "" 10
# Typing restarts the debounced load: the "ro" load is canceled in its 250 ms sleep,
# so its request never goes out.
type #query "ro"
advance 100
type #query "roc"
advance 249
expect text label @0 "searching..."
advance 121
expect text label @0 "roc-lang"
expect requests "GET http://a.test/?q=roc"
expect model "query: \"roc\""
expect model "hits: Ready([\"roc-lang\"])"
# An error status is written into the model as Failed.
type #query "x"
advance 260
expect text label @0 "error: Status(503)"
expect model "hits: Failed(Status(503))"
expect requests "GET http://a.test/?q=roc" "GET http://a.test/?q=x"
# The second input: a keyed task per keystroke; the Stop button cancels it in its request.
type text_input "ro" @1
advance 260
click text "Stop"
advance 100
expect text label @1 ""
expect counters canceled=2 requests=3 running=0
```

Line by line:

- **`args "http://a.test"`** is what `init!` gets as its arguments (the first line only).
- **`sim`** starts the simulation host. Time is virtual: it moves only by `advance`. HTTP is
  answered by the `route` lines. Nothing touches the network, so the test is fast and deterministic.
- **`route METHOD URL STATUS "body" [MS]`** answers a request for `METHOD URL` after `MS`
  milliseconds of virtual time. A request with no route gets a network error. The first
  line for a method and URL wins: a second answer for the same request needs another URL.
- **`type #query "ro"`** puts the text into the input with id `query` and fires its `input` handler.
  The app's `Dvui.id("query")` gives the node its id.
- **`advance 249`** moves the clock: sleeps end and routed responses arrive, in order.
- **`expect text label @0 "searching..."`** checks the text of the first `label`. The app has two
  labels, so `@0` picks the first.
- **`expect requests ...`** checks every request the app has made so far, in order. "The stale
  request never went out" is now one line; you do not need a golden trace.
- **`expect model "..."`** checks the model itself (`Str.inspect` of it), not only what the window
  shows. A substring is enough; `expect model = "..."` compares the whole text.
- **`click text "Stop"`** clicks the element whose whole text is "Stop". You need no `Dvui.id` for
  the common case.
- **`expect counters canceled=2 requests=3 running=0`** checks the task counters by name (any
  subset).

Run it, and the output is one line per step, then the result:

```
[boink-test] examples/dvui/search_l3/search.test.txt (sim)
mount: 5 hole calls, 12 tree ops, 2 blocks, 12 nodes
ok 1: args "http://a.test"
ok 7: sim
  @0 t1 start [task]
...
ok 35: expect counters canceled=2 requests=3 running=0
passed: 5 events, law after each; live 0, tree nodes left 0
PASS examples/dvui/search_l3/search.test.txt
```

The `  @<ms> ...` lines are the task trace: every start, sleep, request, response, write, cancel and
end, with its virtual time. For example, this is where the "ro" load dies in its sleep:

```
ok 15: type #query "roc" (5 hole calls, 6 tree ops)
  @100 t2 cancel (node gone)
  @100 t3 start [roc]
  @100 t2 sleep: canceled
  @100 t2 write dropped (canceled)
  @100 t2 end (canceled)
```

### When a step fails

The run stops at the first failing step, prints what it expected and what it got, and exits with
code 1:

```
FAIL line 21: expect model "query: \"rocc\""
  model does not contain "query: "rocc"":
    { api: "http://a.test", hits: Ready(["roc-lang"]), other: "", other_hits: [], query: "roc" }
```

An interaction must hit **exactly one** node. A selector that matches two nodes with the handler
fails; it does not silently take the first:

```
FAIL line 3: type text_input "ro"
  2 elements match text_input with a "input" handler; add @n to pick one:
    @0: text_input#query
    @1: text_input
```

When nothing matches, the runner names the nearest selectors or texts:

```
FAIL line 3: type #qeury "ro"
  no element matches the selector with a "input" handler: #qeury @0 (0 match(es) without one)
  nearest: #query, column, button, label, task
```

An inline `expect` in your app code that fails while the test runs also fails the step. Its message
is on standard error.

### Every seed

```sh
zig-out/dvui/search --boink-test examples/dvui/search_l3/search.test.txt --boink-seeds 0..20
```

The simulation runs timers that are due at the same virtual time in an order chosen by a seed. The
default seed 0 runs them in start order. `--boink-seeds 0..20` runs the test once per seed. Every run
must pass, and the step lines must be the same in every run. The trace lines may differ, since
same-time events may come in another order. A failing seed is printed with the command that
replays it:

```
[boink-test] seed 7: exit code 1 (replay: --boink-test examples/dvui/search_l3/search.test.txt --boink-seeds 7)
```

Use this when your app has two things that can finish at the same moment. It shows whether the
result depends on which one wins.

### A golden trace

```sh
zig-out/dvui/search --boink-test examples/dvui/search_l3/search.test.txt --boink-golden examples/dvui/search_l3/search.test.expected --boink-update   # write it
zig-out/dvui/search --boink-test examples/dvui/search_l3/search.test.txt --boink-golden examples/dvui/search_l3/search.test.expected                # compare
```

The golden is the whole output of the first run, task trace included. It pins down the exact order
of every start, cancel and write. Commit it next to the test.

## 2. Which host runs a file

Each file's steps choose the host. Nothing about the file's name or location matters.

| The file has | Host | Time | Network |
|---|---|---|---|
| a `sim` line | simulation | virtual (`advance`) | `route` lines only |
| a `real` line | the real host, headless | wall clock (`wait`, `until`) | real HTTP and WebSockets; `route` lines intercept |
| a window step (`screenshot`, `idle`, `close`, `focus`, `expect title`) | a real window (the `-Ddvui` build) | wall clock | real |
| none of these | the headless engine (no tasks run) | none | none |

Every run is a child process with a time limit (`--boink-timeout`, default 120 s). A crash, a hang or
a stack overflow fails that run; it cannot take the runner down. The driver itself stops after
10,000 lines and after 10,000 task turns in one step.

**Real mode without a server.** In a `real` test, a `route` line answers the request on the host
after `MS` milliseconds of wall time. The network is never asked. Requests without a route go out
as usual:

```
args "http://a.test"
real
route GET http://a.test/?q=roc 200 "roc-lang" 50
type #query "roc"
until 3000 expect text label @0 "roc-lang"
expect requests "GET http://a.test/?q=roc"
```

**Window tests** (`-Ddvui`) open a real window. Events go in through DVUI's event API, between
real frames, and the render law is checked after every turn. Start the file with `args "..."` if the
app needs arguments, and end it with `close`. Without `close`, the window stays open until the time
limit kills the run. An example:

```
expect title "Counter"
click button#inc
click text "+"
expect text label "2"
expect model = "{ count: 2 }"
screenshot ".tmp/screens/counter.png"
idle 2000
close
```

**Window decorations** (the title bar the host draws on Wayland, `decor.zig`). Window scripts have
`decor minimize|maximize|close [SEL]` (a click on the bar's button), `expect decor app|server|libdecor|system|none`,
`expect maximized true|false [SEL]`, and `expect hit X Y RESULT [SEL]`: SDL's hit test at a window
point (logical px, negative from the far edge; `normal`, `draggable`, `resize_top`, `resize_bottom_right`, ...).
A `decor close` arrives one frame later through SDL, as the compositor's close would: follow it with
`until ... expect`. Moving and resizing by hand need a real pointer grab, which a script cannot do.
Two more checks cover that:

- **Real input (opt-in, `tests/dvui/window/realinput.py`).** It drives *your* pointer through a
  virtual mouse (`/dev/uinput`; no root when logind gives your user the device, as on a desktop
  session). It never runs unless you ask:

  ```
  BOINK_REAL_INPUT=1 zig build dvui-test-window -Ddvui
  # or, on a built app:
  BOINK_REAL_INPUT=1 python3 -I tests/dvui/window/realinput.py zig-out/dvui/counter [--x11]
  ```

  It opens the counter with the host's title bar and waits up to 20 s for you to move the pointer
  into the window. Then, for about 10 s, it drags the bar (the press must not reach the app, and
  the pointer must end at the same point of the window), drags the bottom-right corner (`resized`,
  larger), maximizes with the bar's button (`maximized`), and minimizes (`minimized`; the pointer
  no longer reaches the window). It presses only while the window has the focus and the pointer is
  over the target point, and stops at any `leave` or `blur`. It releases the button and removes the
  device on every exit (failure, Ctrl+C, the 90 s alarm). Do not touch the mouse while it runs.
  `--dry-run` runs the same steps against a simulated compositor and injects nothing;
  `dvui-test-window` always runs the dry run.
- **Guided check (about a minute, `tests/dvui/manual/decor.sh`).** You do each step with your
  own mouse; the window events check it:

  ```
  tests/dvui/manual/decor.sh              # Wayland, the host's title bar
  tests/dvui/manual/decor.sh x11          # X11 (XWayland), the window manager's
  tests/dvui/manual/decor.sh server       # the compositor's decorations (KDE, sway, ...)
  tests/dvui/manual/decor.sh libdecor     # the system's libdecor plugin
  tests/dvui/manual/decor.sh --exe zig-out/dvui/myapp
  ```

  The steps are: drag the title bar, resize from a corner, minimize and bring the window back from
  the dock, maximize and restore, close. Each step has 30 s and prints PASS or FAIL. A summary
  follows, and the exit code is 1 on any failure. Wayland tells an app nothing about its position,
  so a move there counts when the compositor's grab is seen (the press does not reach the app; the
  pointer leaves and comes back at the same point of the window). If the grab is not seen, the
  script asks you to confirm the move.

Both read the host's window events: `BOINK_LOG_WINDOW=1` prints them as `[win] ...` lines on
standard error (`mode`, `size`, `decor` with the button positions, `motion`, `down`, `up`,
`enter`, `leave`, `focus`, `blur`, `minimized`, `maximized`, `restored`, `moved`, `resized`,
`close`; window coordinates).

## 3. The script language

A line is a verb and its words. `# ` (a hash, then a space or the line end) starts a comment;
`#id` is a selector. A word is a bare word or a "quoted string" with `\"`, `\\`, `\n` and `\t`.
`@n` anywhere on a line picks the nth match, counting from 0.

**Selectors** are CSS-like: `tag`, `#id`, `.class`, `tag#id.class`, and descendants separated by
spaces (`"column button"`; quote a selector that has spaces). A subscription or task node matches
by its kind (`task`, `every`, ...). In an interaction verb, `text "..."` in place of `SEL` matches
the elements whose whole text is exactly that.

### Interactions

An interaction targets the nodes that match `SEL` **and** have a handler for its event. Exactly one
must match, unless `@n` is given.

| Line | Does |
|---|---|
| `args "a\nb"` | (first line) the arguments of `init!`, joined by newlines |
| `click SEL [@n]` | fires `click` |
| `type SEL "text" [@n]` | sets the input's text and fires `input`; focuses it |
| `submit SEL [@n]` | fires `submit` |
| `key NAME` | a key, with `ctrl+`, `shift+`, `alt+` or `cmd+`: it goes to the focused widget and to the `<boink:key>` shortcuts and `keydown` handlers. See below |
| `toggle SEL [@n]` | fires `change` with the opposite of `checked` |
| `slide SEL NUMBER [@n]`, `pick SEL KEY [@n]` | fire `change` with the value |
| `fire SEL EVENT "data" [@n]` | any handler event (`fire task task ""` starts a task node) |
| `write "text"` | (DVUI, window) types into the focused widget at its caret |
| `click_at SEL DX DY [@n]` | (DVUI) a click at an offset in the node's rect (its border box, without the gap before it) |
| `focus SEL [@n]` | (window) clicks the node unless it has the focus |

**Keys.** `NAME` is a key name of `dvui.enums.Key` (`a`, `one` or `1`, `up`, `escape` or `esc`,
`f5`, `page_down`, ...). The shortcuts that match take the key, and if none matches, the `keydown`
handlers get it. A key that nothing takes does nothing. The DVUI and window builds give the key to
DVUI, so it does all that a real key press does. The headless host has no widgets and does less:

- A focused `text_input` or `text_area` keeps a key with no Ctrl, Alt or Cmd, other than Escape and
  F1 to F25. No shortcut runs for it, and the key types nothing (use `type`).
- `enter` submits the focused node, or the `form` around it, when it has a `submit` handler.
- It does not know the keys that DVUI keeps for itself, such as copy and paste.
- Tab does not move the focus, and Alt+Left does not go back (use `back`).

```
key ctrl+s
expect text label "saved"
```

### Expectations

| Line | Holds when |
|---|---|
| `expect text SEL "text" [@n]` | the text of the node and its descendants equals it |
| `expect texts SEL "a" "b" ...` | the texts of every match, in document order |
| `expect attr SEL NAME "v" [@n]` | an attribute equals it (`"<none>"` when absent) |
| `expect checked SEL true\|false [@n]` | |
| `expect count SEL N` | N elements match |
| `expect model "substring"` | `Str.inspect` of the model contains it |
| `expect model = "exact"` | ... equals it |
| `expect requests "GET URL" ...` | every HTTP request so far, as `METHOD URL`, in order (none: `expect requests`) |
| `expect counters NAME=N ...` | the task counters below; `NAME=_` means any value |
| `expect tasks "name key" ...` | the live task nodes, in document order |
| `expect running N` | N live tasks |
| `expect started N` | (no `sim`/`real`) tasks recorded so far |
| `expect abandoned N` | tasks abandoned so far (a crash, a stack overflow, the watchdog) |
| `expect now MS` | (sim) the virtual clock |
| `expect calls N` | hole calls of the last step (a budget for "cheap" handlers) |
| `expect law` | the render law: the window's tree equals `View.render` of the model (also checked after every step) |
| `expect html "..."` | the canonical dump of the tree |
| `expect blocks N` | live blocks |
| `mark SEL`, then `expect kept SEL` | the matches are the same nodes (moved, not mounted again) |
| `expect task_log "+arg" "-arg" ...` | task node mounts (+) and frees (-) since the last such line |
| `expect title "text"` | (window) the window title |
| `expect dispatched "event tag#id data" ...` | (DVUI, window) the records run by the last step |
| `expect edit SEL "text"`, `expect focused SEL`, `expect splices N`, `expect disabled N`, `expect restyled N`, `expect themes N` | (DVUI) widget state |
| `expect rects "FILE"`, `expect styles "FILE"` | (DVUI) layout and style goldens next to the script (`--boink-update` writes them). A rect is a widget's border box from the CSS layout; under `BOINK_LAYOUT=dvui` (the deprecated DVUI layout) rect goldens are read from a `dvui/` folder next to `FILE` |
| `checks "line\nline"` | the tree check lines the next step must report (a negative test) |
| `expect tween SEL "alpha=A dx=X dy=Y height=H width=W" [@n]` | (E8, `dvui.Tween`) the values the node is drawn with now, any of them, within 0.001; with no play its own state (`alpha=1 dx=0 dy=0 height=1 width=1`). A `play:` loop counts in the values, and each one that runs counts in `expect transitions N` |
| `expect leaving N` | (E8) N top nodes of leaving blocks: drawn while their outro plays, not hit, not in the render law |
| `expect transitions N` | headless: N tween plays running; DVUI: transitions, enter animations and tween plays unfinished in the last frame |
| `motion reduce\|full` (or `no-preference`) | reduced motion: a tween without `.always()` does not play, a leaving node goes at once (DVUI: transitions too); a `media` subscription gets `reduce` or `no-preference` |
| `scheme light\|dark` | the system color scheme (`theme_auto`, `media` subscriptions) |
| `dvui STEP` | (E8e) STEP runs under DVUI only; the headless host skips it (`skip N:`). For facts of the layout, such as a FLIP play, which needs the places items are drawn at, or the cull of a list. The gates that run `dvui` lines are in the table below |

**The gates of the DVUI walk.** `zig build dvui-test-walk -Ddvui` links each app with the walk
host (`libdvui-host-walk.a`: `main_dvui.zig` on DVUI's testing backend). Each script runs at
`--opt=speed` and `--opt=dev`, with the Taffy layout and again with `BOINK_LAYOUT=dvui`. A line
that depends on the layout (for example the exact range of rows walked after a scroll) must give
the same result with the two layouts. `-Ddvui-only=NAME` runs one app.

| Apps | Built with | Script | Runner |
|---|---|---|---|
| the `.roc` apps of examples/dvui and tests/dvui/apps | `roc build` | tests/dvui/scripts/NAME.txt | `--script` |
| `tpl-lazy`, `tpl-fade` (examples/dvui/lazy and fade) | `boink build` | the app's own script (`lazy.txt`, `fade.txt`) | `--boink-test`: the `dvui` lines run |

`zig build dvui-tpl` runs all the examples/dvui apps on the headless host, which skips the
`dvui` lines. Thus the cull lines of `window.txt` (`dvui expect culled`, `walked_max`, `shown`,
`dvui scroll` with 0 hole calls) run only in `dvui-test-walk`.

**Counters** (`expect counters`), cumulative over the run:

| Name | Counts |
|---|---|
| `started` | tasks started (`start!`, `spawn!` children) |
| `canceled` | tasks canceled (each task once; a cascade counts every task it reaches) |
| `ended` | tasks that ended (returned, canceled, crashed or abandoned) |
| `writes` / `dropped` | model writes applied / dropped (the task was canceled, or its block is gone) |
| `defers` | `defer!` writes applied |
| `requests` | HTTP requests made (routed ones too) |
| `applied` / `stale` | (real) completions applied / dropped because their wait was canceled |
| `abandoned` | tasks abandoned |
| `running` | live tasks now |

### Time, network and hosts

| Line | Does |
|---|---|
| `sim [SEED]` | the simulation host (the seed orders same-time timers; `--boink-seeds` overrides it) |
| `advance MS` | (sim) moves the virtual clock, firing timers, routed responses and `every` ticks (at the multiples of the period, on a clock from 0; data the tick time in ms) in order. Tween plays (E8) run on this clock headless; in the DVUI walk `advance` also runs MS / 100 frames of DVUI's clock (MS a multiple of 100), so one script runs in both |
| `route METHOD URL STATUS "body" [MS]` | answers that request after MS ms (sim: virtual; real: wall time, no network) |
| `max_tasks N` | lowers the live-task limit (R15) |
| `real` | the real host: wall clock, HTTP, stdio, WebSockets |
| `wait MS` | (real, window) runs the loop for MS ms |
| `until MS expect ...` | (real, window) runs the loop until the expectation holds, at most MS ms |
| `idle MS [MAX_CPU_MS]` | (window) MS ms with nothing to do; CPU time must stay under MAX_CPU_MS (default 2 %) |
| `screenshot "PATH"` | (window) the next frame as a PNG |
| `close` | (window) a close request, as the window manager sends it |

WebSockets in the simulation talk to a scripted peer:

| Line | Does |
|---|---|
| `ws URL accept [MS]`, `ws URL refuse "why" [MS]`, `ws URL fail "why" [MS]` | how the next connect to URL is answered |
| `ws URL send "text"` | the peer sends a message on the newest open connection to URL |
| `ws URL close CODE "reason"`, `ws URL drop` | the peer closes it, or the transport breaks |
| `expect sent URL "text"`, `expect sent URL close CODE`, `expect sent URL none` | the oldest unchecked thing the app sent to URL |
| `expect conns N` | connections not released yet |

Files, programs and the desktop (`pf.File`, `pf.Process`, `pf.Clipboard`, `pf.Desktop`).
In the simulation they never touch the machine; in `real` they are the real thing:

| Line | Does |
|---|---|
| `file PATH "content"`, `file PATH none` | (sim) the virtual file system, before or after `sim`; a change wakes the watches on it or on its directory |
| `expect file PATH "content"`, `expect file PATH none` | (sim) what the app wrote (or deleted) |
| `process PROGRAM CODE "stdout" [MS]` | (sim) `Process.run!`/`spawn!` of PROGRAM exits with CODE after MS ms, with that output (one rule per run, the last one stays) |
| `chooser "PATH"`, `chooser dismiss` | (sim) the answer of the next file chooser |
| `env NAME "value"` | an environment variable for `Desktop.env!` (both hosts; over the real environment) |
| `clipboard "text"`, `expect clipboard "text"` | the clipboard (sim, and the headless real host) |

`Desktop.open!` and `notify!` are trace lines in the simulation (`open URL`). Headless real
runs answer a chooser with `BOINK_CHOOSER` (a path, or `dismiss`). An example with all of them:
`tests/dvui/sched/notes.scm` (for `examples/dvui/notes_l3/notes.roc`).

### Random events (monkey mode)

`monkey SEED STEPS [MS]` fires STEPS random events: each picks a live element that has a
`click`, `input`, `change` or `submit` handler and fires it with random data (a short text,
true or false, a number); in the simulation the clock then moves 0 to MS ms (default 300).
After every event the usual checks run (the render law, the engine and tree checks, inline
`expect`s, task failures), so it finds the event sequences your scripts did not think of.
Each event prints `  monkey N: click button#save ""`; the first failure stops the run and
names the step. The same SEED gives the same events, so `monkey SEED N` with the failing N
replays it. `--boink-monkey SEED STEPS` adds it after every script of a `--boink-test` run (with
`--boink-seeds`, the same events in every seed). Set up what the app needs first (`route`,
`file`, `process`), or the random clicks just hit network errors (which is a test too).

## 4. Flags

All the platform's own flags start with `--boink-`, so they never collide with your app's arguments.
Everything after `--` goes to `init!` untouched.

| Flag | |
|---|---|
| `--boink-test FILE...` | run test scripts |
| `--boink-seeds A..B` or `N` | simulation scripts: one run per seed; the step lines must agree |
| `--boink-golden FILE` | compare the first run's whole output with FILE |
| `--boink-update` | write the `--boink-golden` file, and the `expect rects/styles` goldens |
| `--boink-report FILE.json` | a JSON report (below) |
| `--boink-timeout SEC` | the time limit of each run (default 120) |
| `--boink-monkey SEED STEPS` | after each script, STEPS random events with the checks after each (above) |
| `--boink-run` | the app headless on the real host, no window (tool mode) |
| `--boink-check` | the render law after every turn and an exit check (live allocations, tasks, threads, fds) |
| `--boink-trace` | the task trace on standard error (real mode and window) |
| `--boink-trace=FILE.json` | the real host's trace as Chrome trace events: open FILE.json in [Perfetto](https://ui.perfetto.dev) or `chrome://tracing`; a track per task (named by its path), a span per task's life and per wait (`wait kind N`, the kinds of DESIGN.md 5.3), the other trace lines as instants |
| `--boink-version`, `--boink-help` | |

The older spellings still work: `--script FILE` (one run, no child process), `--run`, `--smoke`,
`--input FILE` (window), and the environment variables `BOINK_SIM_SEED`, `BOINK_CHECK`, `BOINK_TRACE`
and `BOINK_GOLDEN_WRITE`. A flag sets the same thing as its variable.

To measure the time of frames with `--input`, set `BOINK_CHECK=0`. Without it, a script renders the
whole view once more in each turn, for the render law, and that can take longer than the frame.

### The JSON report

`--boink-report FILE.json` writes one record per file, run and step, for a program to read (CI, an
editor, an agent):

```json
{"files": [{"file": "examples/dvui/search_l3/search.test.txt", "mode": "sim", "status": "pass",
            "golden": "equal",
            "runs": [{"seed": 0, "status": "pass", "exit": 0, "timed_out": false, "signal": 0,
                      "differs": null,
                      "summary": "passed: 5 events, law after each; live 0, tree nodes left 0",
                      "steps": [{"line": 1, "status": "ok", "text": "args \"http://a.test\""},
                                {"line": 21, "status": "fail", "text": "expect model ...",
                                 "message": "model does not contain ..."}]}]}],
 "passed": true, "files_failed": 0, "runs": 21}
```

`steps` is given for the first run and for every failing run (`null` for the others). `golden` is
`"equal"`, `"differs"`, `"missing"`, `"written"` or `null`. `differs` names the first step line where
a seed's run differs from the first run.

## 5. What a test cannot see yet

- `Io.scripted` runs a task's logic with no host, but only from a small effectful program
  (`tests/dvui/scripted/`, run by `zig build test`), not from an `expect`: a task is
  effectful, and an `expect` cannot call it. It drops writes, so it checks what a task
  *returns*, not what it *did*. To test writes, use `--boink-test`. Pure logic (named
  handlers, a component's actions, a lens with `Lens.lawful`) is tested with `expect`.
- A window step in the headless build fails with a message that names the window build.
- Typed tests in Roc (a `pf.Sim` module, improve-C T3) are not built: a test script covers the
  same ground, and a typed one needs a second app entry point in the platform (DESIGN.md
  "Batch 3C").
