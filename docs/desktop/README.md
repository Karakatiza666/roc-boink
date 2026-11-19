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
| [COOKBOOK.md](COOKBOOK.md) | Recipes: parallel fetch, debounced search, bounded concurrency, form checks, sockets, CLI tools, styling, components, shared state, tests |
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

Your own app can live anywhere. Its header must point at `platforms/desktop/main.roc`, `packages/core/main.roc` and `packages/dvui/main.roc` with paths relative to the app file. There is no released desktop platform bundle yet: apps build from this checkout.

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

## The layers

```
 your app.roc ──▶ packages/dvui  (Dvui, Prop, Style, Color, Theme)  ──▶ packages/core
     │                                                                    ▲ (View, Lift, Lens, Ctx, Io, Remote, TestHost)
     └──▶ platforms/desktop  (Task, WebSocket, Args; the Zig host) ───────┘
```

| Layer | Path | Release name | Header alias | You use |
|---|---|---|---|---|
| core | `packages/core/` | `shpadoinkle` | `core` | `View`, `Lens`, `Lift`, `Io` (tasks), `Remote`, `Ctx` (handlers that start tasks), `TestHost` (pure tests) |
| frontend | `packages/dvui/` | `shpadoinkle-dvui` | `dvui` | `Dvui` (windows, layout, widgets, events, `each`/`focus`/`show`/`switch`, task nodes), `Prop`, `Style`, `Color`, `Theme` |
| platform | `platforms/desktop/` | `shpadoinkle-desktop` | `pf` | `Task` (`spawn!`, `scope!`, `all!`, `race!`, `timeout!`), `WebSocket`, `Args`; the Zig host with DVUI, fibers, HTTP(S), stdio |

The app, `dvui` and the platform must name the same `core`, so they all see one `View`, `Ctx` and `Io` type. The same core runs the web block platform (`packages/html`, `platforms/shpadoinkle`). A view that uses only core moves between the two. A `Dvui` view does not.

The design and its reasons are in [docs/gpu/DESIGN.md](../gpu/DESIGN.md). Sections 4 and 5 hold the API and the rules.
