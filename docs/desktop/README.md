# Shpadoinkle on the desktop

Native Linux apps in Roc with the Shpadoinkle model. The GPU draws the UI with [DVUI](https://github.com/david-vanderson/dvui) on SDL3. The app is the same shape as a web Shpadoinkle app:

- `view : View(Model)` is a value. You build it once. Holes such as `text_of(|m| ...)` read the model.
- A handler is a function from the old model to the new one: `on_click(|m| { ..m, count: m.count + 1 })`.
- Effects are **tasks**: direct-style Roc functions `Io(s) => Try({}, [Canceled, ..e])`. A task waits in place (HTTP, timers, stdin, WebSockets) and changes the model with `io.write!`. Every task has an owner (a view node, a handler, a scope). When the owner goes, the task is canceled and its later writes are dropped.

```roc
app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.View
import core.Ctx
import dvui.Dvui

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Counter"), Dvui.size(320, 200)],
		[
			Dvui.row(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.button([Dvui.on_click(|m| { count: m.count - 1 })], [Dvui.text("-")]),
					Dvui.text_of(|m| m.count.to_str()),
					Dvui.button([Dvui.on_click(|m| { count: m.count + 1 })], [Dvui.text("+")]),
				],
			),
		],
	)
```

## Docs

| Page | For |
|---|---|
| [FIRST_HOUR.md](FIRST_HOUR.md) | A guided path through the 9 concepts you need, one small app that grows step by step |
| [COOKBOOK.md](COOKBOOK.md) | Recipes: parallel fetch, debounced search, bounded concurrency, form checks, sockets, CLI tools, styling, components, shared state, files and programs, timers, errors users see, tests |
| [CONCEPTS.md](CONCEPTS.md) | The reference: owners, keys, cancellation, the rules R1 to R18, the render law, gates and hints, lens laws |
| [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Compile errors, check failures, crashes, compiler bugs, window problems |
| [TESTING.md](TESTING.md) | `--shp-test`: test scripts, the simulation host, seeds, the JSON report |

## Setup

You need Linux (x86_64 or arm64), `curl` and `python3`. The window build loads X11 or Wayland at run time. SDL3 and DVUI are compiled from source, so no system SDL is needed.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0 and the pinned Roc nightly (.roc-version) into tools/
```

The platform is built and tested with one Roc nightly, `nightly-2026-11-15-f25da45` (`.roc-version`, and the `roc:` line of every package header). Use `tools/roc/roc` and not some other `roc` on your `PATH`.

The first `-Ddesktop` build fetches DVUI and SDL3 into Zig's cache (`~/.cache/zig/p`). On a machine without network, run `tools/zig/zig build --fetch=all -Ddesktop` once while you are online.

## Run an app in a window

```sh
tools/zig/zig build desktop-run -Ddesktop -Dapp=examples/desktop/todos.roc
```

This builds the app (`roc build --opt=speed`), links it with the window host, installs it as `zig-out/desktop/todos` and runs it. Arguments after `--` go to the app's `init!` (one string, joined by newlines; read them with `pf.Args`):

```sh
tools/zig/zig build desktop-run -Ddesktop -Dapp=examples/desktop/search.roc -- http://localhost:8080
```

After that, run the binary directly:

```sh
zig-out/desktop/search http://localhost:8080        # a window
zig-out/desktop/search --shp-run -- http://...      # headless, no window (tool mode)
zig-out/desktop/search --shp-help                   # all --shp-* flags
```

Your own app can live anywhere. Its header must point at `platforms/desktop/main.roc`, `packages/core/main.roc` and `packages/dvui/main.roc` with paths relative to the app file. To build apps without this checkout, use the SDK archive ([Release](#release)).

**Wayland.** On some GNOME setups the libdecor GTK plugin aborts the process. So on Wayland the host does this:

1. It uses a cairo-only libdecor plugin directory when there is one (`SHP_LIBDECOR_DIR`, or `libdecor/` next to the binary).
2. Otherwise it uses X11 through XWayland when `DISPLAY` is set.
3. Otherwise it uses Wayland without libdecor. Where the compositor draws no title bars, the window then has none.

`SHP_VIDEO=x11` or `SHP_VIDEO=wayland` forces a choice. If you set `SDL_VIDEO_DRIVER` or `LIBDECOR_PLUGIN_DIR` yourself, the host keeps them.

The examples in `examples/desktop/`:

| App | Shows |
|---|---|
| `counter.roc` | The smallest app |
| `todos.roc` | `each`, a theme switch, `Style`, write hints |
| `signup.roc` | Form widgets, `styled`, `on_click_run` |
| `search.roc` | Search as you type: `load` keyed by the query, `on_input_latest`, a test script |
| `dashboard.roc` | Five requests at once with partial results, `Task.all!`, `Task.timeout!` |
| `mirrors.roc` | `Task.race!` inside `Task.all!` inside `Task.timeout!` |
| `uploads.roc` | A queue with at most 3 uploads at once, per-row tasks, `defer!` |
| `checks.roc` | Per-field server checks, then a submit that waits for them (`when!`) |
| `chat.roc` | Two WebSockets with reconnect and backoff, typing timers |
| `ticker.roc` | One socket per row, shared state, a `sync!` task that follows the model |
| `lines.roc`, `stdio.roc` | Tool mode: stdin to HTTP to stdout, `io.exit!` |
| `notes.roc` | Files (chooser, atomic autosave, a watch), `Process.run!`, the clipboard, `Desktop.open!`, `Timer.every!`, `task_or` |
| `lookup.roc` | The cookbook's "Testing a task" (`lookup.test.txt`, run in CI) |

## The layers

```
 your app.roc ──▶ packages/dvui  (Dvui, Prop, Style, Color, Theme)  ──▶ packages/core
     │                                                                    ▲ (View, Lift, Lens, Ctx, Io, Remote, TestHost)
     └──▶ platforms/desktop  (Task, WebSocket, File, Process, Timer, ...; the Zig host) ┘
```

| Layer | Path | Release name | Header alias | You use |
|---|---|---|---|---|
| core | `packages/core/` | `shpadoinkle` | `core` | `View`, `Lens`, `Lift`, `Io` (tasks), `Remote`, `Ctx` (handlers that start tasks), `TestHost` (pure tests) |
| frontend | `packages/dvui/` | `shpadoinkle-dvui` | `dvui` | `Dvui` (windows, layout, widgets, events, `each`/`focus`/`show`/`switch`, task nodes), `Prop`, `Style`, `Color`, `Theme` |
| platform | `platforms/desktop/` | `shpadoinkle-desktop` | `pf` | `Task` (`spawn!`, `scope!`, `all!`, `race!`, `timeout!`), `WebSocket`, `Args`, `File`, `Process`, `Timer`, `Clipboard`, `Desktop`; the Zig host with DVUI, fibers, HTTP(S), stdio |

The app, `dvui` and the platform must name the same `core`, so they all see one `View`, `Ctx` and `Io` type. The same core runs the web block platform (`packages/html`, `platforms/shpadoinkle`). A view that uses only core moves between the two. A `Dvui` view does not, but its tasks do: `Html` has the same task handlers (`on_click_run`, `on_click_latest`, `on_input_latest`, `on_submit_run`) and task nodes with the same types, so an `Io(Model) => ...` task runs unchanged on the web, `pf.Task` and `pf.WebSocket` included (not files, processes or stdin; the browser's WebSocket has no Ping or Pong and closes a scope's connection with 1000, see `platforms/shpadoinkle/WebSocket.roc`). `examples/chat.roc` is the task code of `examples/desktop/chat.roc` under an `Html` view.

The design and its reasons are in [docs/gpu/DESIGN.md](../gpu/DESIGN.md). Sections 4 and 5 hold the API and the rules.

## Platform resources

Besides HTTP (`io.request!`), stdio and WebSockets, tasks reach the machine through these modules. Each takes the task's `Io`; every wait is a cancellation point; what a call starts (a watch, a child process) belongs to the task and ends with it.

| Module | Functions |
|---|---|
| `pf.File` | `read!`, `read_max!`, `read_text!`, `write!`/`write_text!` (atomic), `list!`, `delete!`, `make_dir!`, `watch!`, `pick_open!`, `pick_save!`, `pick_dir!` (the system's chooser), `data_dir!` |
| `pf.Process` | `run!` (bounded output; canceling kills the child), `spawn!` (a `Proc`: `read_line!`, `write!`, `close_stdin!`, `wait!`, `kill!`; owned by its scope) |
| `pf.Timer` | `every!` (no drift, late ticks skipped), `debounce!`, `monotonic!` |
| `pf.Clipboard` | `text!`, `set_text!` |
| `pf.Desktop` | `open!` (a URL or file in its default app), `notify!`, `env!` |
| `core.Io` | `Io.restrict` (an `Io` limited to some groups of operations, for library code), `Request.max_bytes` |

Recipes: [COOKBOOK.md](COOKBOOK.md#files-other-programs-the-clipboard). Paths are strings, not capability handles: a grant-based file API (a directory handle that can only reach below it) was considered and left for later (docs/gpu/DESIGN.md "Batch 3C"); `Io.restrict` covers the case of a library that should not touch files at all.

## Release

Release path B: the platform carries a prebuilt, stripped host, so **`roc build app.roc` alone makes the executable** (no Zig and no checkout). The executable needs only the system's glibc (2.31 or newer, x86_64); SDL3 and DVUI are inside it. X11 or Wayland libraries are loaded at run time.

```sh
scripts/package-desktop.sh sdk 0.1.0        # dist/desktop-0.1.0/shpadoinkle-desktop-0.1.0.tar.gz
scripts/package-desktop.sh smoke            # the SDK unpacked elsewhere builds and runs its examples
tools/zig/zig build desktop-release-smoke -Ddesktop   # the same as a build step
scripts/package-desktop.sh app examples/desktop/notes.roc   # one app as a tarball
```

- **The SDK archive** holds `shpadoinkle-desktop/` (the platform: Roc modules and `targets/x64glibc/` with `libhost.a`, `libSDL3.a`, the C start file and glibc stub libraries), `shpadoinkle-desktop-headless/` (the same without the window, for command-line tools: 2 MB executables instead of 10 MB), `shpadoinkle/` and `shpadoinkle-dvui/` (the packages), `examples/` with headers pointing at those folders, and `THIRD_PARTY_LICENSES.md` (DVUI, SDL3, stb, tls-records, Zig's runtime, the Roc builtins). Unpack it and `cd examples && roc build counter.roc && ./counter`.
- **An app tarball** (`app`): `bin/<app>` (stripped), the app's `assets/` folder next to it (a font given by a relative path is also looked for next to the executable; an image path is read from the working directory only, so start the app from `bin/` or give absolute paths), `share/applications/<app>.desktop`, an icon (`APP_ICON=icon.png`), the licenses.
- `zig build desktop-release [-Ddesktop]` builds only the prebuilt hosts (`zig-out/desktop-release/`).
- In this checkout the platform stays on path A (`output: Archive`, linked by `zig build`): the package script rewrites the target for the release.
- `scripts/api-check.sh [REF]` checks the examples of an earlier release (a tag) against the working tree; a failure is a breaking change (bump `VERSION` in `platforms/desktop/host/main.zig`, add a CHANGELOG line).
