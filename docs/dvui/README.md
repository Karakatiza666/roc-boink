# Boink on the desktop (DVUI)

> Supported target. DVUI is a full target, with routes, forms, keys, animation and dev mode. It runs on Linux (x86_64 and arm64), Windows (x64) and macOS (Apple silicon). The differences from the other targets are in [What is different on DVUI](#what-is-different-on-dvui).
>
> Templates. A DVUI app can write its view as a `.boink` template. Templates go through the schema `packages/dvui/boink.zon` and the `Style.*_wire` encoders. See [TEMPLATES.md](TEMPLATES.md).

Native Linux apps in Roc with the Shpadoinkle model. The GPU draws the UI with [DVUI](https://github.com/david-vanderson/dvui) on SDL3, laid out with CSS (flexbox and grid, by the host's port of [Taffy](https://github.com/DioxusLabs/taffy); CONCEPTS.md, "Layout") and styled with typed props, CSS or Tailwind. The app is the same shape as a web Boink app:

- `view : View(Model)` is a value. You build it once. Holes such as `text_of(|m| ...)` read the model.
- A handler is a function from the old model to the new one: `on_click(|m| { ..m, count: m.count + 1 })`.
- Effects are **tasks**: direct-style Roc functions `Io(s) => Try({}, [Canceled, ..e])`. A task waits in place (HTTP, timers, stdin, WebSockets) and changes the model with `io.write!`. Every task has an owner (a view node, a handler, a scope). When the owner goes, the task is canceled and its later writes are dropped.

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import dvui.Dvui

Model : { count : I64 }

main = App.{ init!, view }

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
| [COOKBOOK.md](COOKBOOK.md) | Recipes: parallel fetch, debounced search, bounded concurrency, form checks, sockets, CLI tools, layout, styling, components, shared state, files and programs, timers, errors users see, tests |
| [CONCEPTS.md](CONCEPTS.md) | The reference: owners, keys, cancellation, the rules R1 to R18, the render law, gates and hints, lens laws, layout (CSS flexbox and grid; the typed props as CSS) |
| [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | Compile errors, check failures, crashes, compiler bugs, window problems |
| [TESTING.md](TESTING.md) | `--boink-test`: test scripts, the simulation host, seeds, the JSON report |
| [TEMPLATES.md](TEMPLATES.md) | `.boink` templates on DVUI: the app, the vocabulary, from `Dvui.roc` to a template, hole calls |

## Setup

You need Linux (x86_64 or arm64), `curl` and `python3`. The window build loads X11 or Wayland at run time. SDL3 and DVUI are compiled from source, so no system SDL is needed.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0 and the pinned Roc nightly (.roc-version) into tools/
```

The platform is built and tested with one Roc nightly, `nightly-2026-12-28-23ebd0a` (`.roc-version`, and the `roc:` line of every package header). Use `tools/roc/roc` and not some other `roc` on your `PATH`.

The first `-Ddvui` build fetches DVUI and SDL3 into Zig's cache (`~/.cache/zig/p`). On a machine without network, run `tools/zig/zig build --fetch=all -Ddvui` once while you are online.

## Run an app in a window

```sh
tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/todos_l3/todos.roc
```

This builds the app (`roc build --opt=speed`), links it with the window host, installs it as `zig-out/dvui/todos` and runs it. Arguments after `--` go to the app's `init!` (one string, joined by newlines; read them with `pf.Args`):

```sh
tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/search_l3/search.roc -- http://localhost:8080
```

After that, run the binary directly:

```sh
zig-out/dvui/search http://localhost:8080        # a window
zig-out/dvui/search --boink-run -- http://...      # headless, no window (tool mode)
zig-out/dvui/search --boink-help                   # all --boink-* flags
```

Your own app can live anywhere. Its header must point at `platforms/dvui/main.roc`, `packages/core/main.roc` and `packages/dvui/main.roc` with paths relative to the app file. To build apps without this checkout, name the release URLs ([Release](#release)).

**Wayland.** The window host uses Wayland when `WAYLAND_DISPLAY` is set, else X11. The title bar comes from:

1. The compositor, when it offers server-side decorations (KDE Plasma, sway and other wlroots compositors, Hyprland, COSMIC).
2. Otherwise, the host itself (GNOME, Weston). It draws a title bar with minimize, maximize and close buttons in the window's own theme, and a thin frame. Drag the bar to move the window. Drag the edges to resize it. Right-click the bar for the compositor's window menu. The close button works like the compositor's close, so `on_close` decides. Child windows get the same bar. `size` is the content's size; the bar comes on top of it.

No libdecor or GTK is needed. Overrides:

- `BOINK_DECOR=app|server|none` forces who draws the decorations.
- `BOINK_DECOR=libdecor` uses the system's libdecor plugins, as do `LIBDECOR_PLUGIN_DIR`, `BOINK_LIBDECOR_DIR`, or a `libdecor/` plugin directory next to the binary.
- `BOINK_VIDEO=x11` or `BOINK_VIDEO=wayland` forces the video driver. A `SDL_VIDEO_DRIVER` you set yourself is kept.

The examples in `examples/dvui/`:

| App | Shows |
|---|---|
| `counter.roc` | The smallest app |
| `todos.roc` | `each`, a theme switch, `Style`, write hints |
| `tests/dvui/apps/todos_css.roc` | the same todos styled with a stylesheet, classes and inline CSS (`Dvui.stylesheet`, `class`, `style("...")`) |
| `examples/dvui/tailwind_l3/todos.roc` | the todos styled with Tailwind v4 classes: `app.css` (Tailwind and the `boink.css` theme preset) generates `tw.css`, compiled in; `--live-css=FILE` reloads it while `tailwindcss --watch` runs (COOKBOOK.md, "Styling with Tailwind") |
| `signup.roc` | Form widgets, `styled`, `on_click_run` |
| `search.roc` | Search as you type: an `effect` keyed by the query, `on_input_latest`, a test script |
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
     └──▶ platforms/dvui  (Task, WebSocket, File, Process, Timer, ...; the Zig host) ┘
```

| Layer | Path | Release name | Header alias | You use |
|---|---|---|---|---|
| core | `packages/core/` | `boink` | `core` | `View`, `Lens`, `Lift`, `Io` (tasks), `Remote`, `Ctx` (handlers that start tasks), `TestHost` (pure tests) |
| frontend | `packages/dvui/` | `boink-dvui` | `dvui` | `Dvui` (windows, layout, widgets, events, `each`/`focus`/`show`/`switch`, task nodes), `Prop`, `Style`, `Color`, `Theme`, `Asset` (an image or font compiled into the app) |
| platform | `platforms/dvui/` | `boink-dvui-platform` | `pf` | `Task` (`spawn!`, `scope!`, `all!`, `race!`, `timeout!`), `WebSocket`, `Args`, `File`, `Process`, `Timer`, `Clipboard`, `Desktop`; the Zig host with DVUI, fibers, HTTP(S), stdio |

The app, `dvui` and the platform must name the same `core`, so they all see one `View`, `Ctx` and `Io` type. The same core runs the web block platform (`packages/html`, `platforms/web`). A view that uses only core moves between the two. A `Dvui` view does not, but its tasks do: `Html` has the same task handlers (`on_click_run`, `on_click_latest`, `on_input_latest`, `on_submit_run`) and task nodes with the same types, so an `Io(Model) => ...` task runs unchanged on the web, `pf.Task` and `pf.WebSocket` included (not files, processes or stdin; the browser's WebSocket has no Ping or Pong and closes a scope's connection with 1000, see `platforms/web/WebSocket.roc`). `examples/chat_l3/app.roc` is the task code of `examples/dvui/chat_l3/chat.roc` under an `Html` view.

The design and its reasons are in [docs/gpu/DESIGN.md](../gpu/DESIGN.md). Sections 4 and 5 hold the API and the rules.

## Platform resources

Besides HTTP (`Http`'s `send!`), stdio and WebSockets, tasks reach the machine through these modules. Each takes the task's `Io`; every wait is a cancellation point; what a call starts (a watch, a child process) belongs to the task and ends with it.

| Module | Functions |
|---|---|
| `pf.File` | `read!`, `read_max!`, `read_text!`, `write!`/`write_text!` (atomic), `list!`, `delete!`, `make_dir!`, `watch!`, `pick_open!`, `pick_save!`, `pick_dir!` (the system's chooser), `data_dir!` |
| `pf.Process` | `run!` (bounded output; canceling kills the child), `spawn!` (a `Proc`: `read_line!`, `write!`, `close_stdin!`, `wait!`, `kill!`; owned by its scope) |
| `pf.Timer` | `every!` (no drift, late ticks skipped), `debounce!`, `monotonic!` |
| `pf.Clipboard` | `text!`, `set_text!` |
| `pf.Desktop` | `open!` (a URL or file in its default app), `notify!`, `env!`; `add_assets!` (images and fonts compiled into the app, below) |
| `core.Io` | `Io.restrict` (an `Io` limited to some groups of operations, for library code), `Request.max_bytes` |

**Images and fonts are compiled into the app** (embedded assets): the executable never reads them from the file system, so it runs from any directory and ships as one file. Roc's file import puts the bytes in the binary; the app hands them to the platform once, in `init!`; the view names them by value:

```roc
import dvui.Asset
import pf.Desktop
import "assets/logo.png" as logo_png : List(U8)
import "assets/Brand.ttf" as brand_ttf : List(U8)

logo = Asset.from_bytes("logo", logo_png)
brand = Asset.from_bytes("brand", brand_ttf)

init! = |_args, _ctx| {
    Desktop.add_assets!([logo, brand])
    { count: 0 }
}
# Dvui.image(logo, []), Dvui.window([Dvui.font_face("Brand", brand)], ...)
```

An asset the view names but the app did not add draws nothing and is a check line. A task may add more at run time (the same name replaces an asset). `pf.File` is for the user's documents, not for the app's own images and fonts.

**Accessibility.** The window host is built with AccessKit (DVUI's adapter: AT-SPI on Linux), so screen readers see the widgets with their roles, names (the text inside, or `Dvui.a11y("name")`, or a `field`'s caption), values and states, and can press buttons. `-Daccesskit=false` builds without it (1.9 MB smaller).

Recipes: [COOKBOOK.md](COOKBOOK.md#files-other-programs-the-clipboard). Paths are strings, not capability handles: a grant-based file API (a directory handle that can only reach below it) was considered and left for later (docs/gpu/DESIGN.md "Batch 3C"); `Io.restrict` covers the case of a library that should not touch files at all.

## Window settings

Put these props on `Dvui.window`.

| Prop | Meaning |
|---|---|
| `Dvui.title("Counter")`, `title_of` | The window title |
| `Dvui.size(320, 200)`, `min_size` | The initial size and the minimum size, in logical pixels |
| `Dvui.latency(Low)` or `Dvui.latency(Smooth)` | How many frames wait for the display: see below |

`Dvui.latency` sets the frame latency of the window surfaces. Put it on the main window. It applies to all windows of the app. The host reads it one time, at start.

| Value | Frames queued | Effect |
|---|---|---|
| `Low` (default) | 1 | Least input lag |
| `Smooth` | 2 | Fewer dropped frames under a high GPU load, about one refresh more input lag |

Only a window app that draws with the GPU (`boink build`, `boink dev`) has this control. A plain `roc build` window app ignores it. The web, Blitz, macOS, Android and iOS targets do not use `packages/dvui`.

## Develop with boink dev

`boink dev app.roc` opens the window, watches the files and sends each change to the app, for an app whose header names the release bundle (as `boink new --platform=dvui` writes it). A markup change needs no build, and the model is kept over a build.

In a checkout of this repository, an app whose header names `platforms/dvui/main.roc` runs the same way, on Linux only. That platform builds only an archive, so boink first builds the window host (`scripts/package-dvui.sh dev-platform`, into `zig-out/dvui-dev-platform/`; the first build takes some minutes) and builds the app on it. `--no-host-build` takes the host of the last run. This host has no GPU. The full table is in [GUIDE](../GUIDE.md#run-a-dvui-app-in-dev-mode).

## Routes

A `routes/` directory next to `app.roc` makes a routed app: each `Page.boink` is a URL and each `Layout.boink` wraps what is below it. `boink new my-app --routes --platform=dvui` writes one. `examples/dvui/routes` is an example. The window keeps the history; the first argument of the app is the start URL. The rules are in [GUIDE](../GUIDE.md#routes-in-a-dvui-window).

## What is different on DVUI

| Item | On DVUI |
|---|---|
| Animation kinds | No `scale`, `blur`, `css` or `Spring` |
| `<a href>` and `--url-scheme` | Not there. Move with `Router.push!` |
| `Http.open!` transfers and `file_body` | Not there |
| GPU | `GpuDevice` and `Gpu` work in a window app that `boink build` or `boink dev` builds (the program calls `GpuDevice.open!`). wgpu-native (`libwgpu_native.so`, `wgpu_native.dll` or `libwgpu_native.dylib`) is beside the program, and `wgpu-native.md` is in the folder `licenses/`. The surface is a canvas: `<canvas gpu="NAME">`, or `Dvui.canvas([Dvui.gpu("NAME")], shapes)`. DVUI draws through the GPU, so the canvas shows the texture of the same pass with no copy. A window app built by plain `roc build` has no GPU host: its GPU calls answer `Unsupported`. With no GPU adapter the app does not open (exit 1, one line on stderr). See [GPU in a DVUI window](../GUIDE.md#gpu-in-a-dvui-window) |
| Reduced motion | Follows the system on Linux (GNOME), Windows and macOS. `BOINK_REDUCED_MOTION` overrides it |
| Screen readers | Not on Linux arm64 |
| Desktop notifications | An error on Windows |

## Release

Release path B: the platform carries prebuilt, stripped hosts, so **`roc build app.roc` alone makes the executable** (no Zig and no checkout). The platform has a host for Linux x86_64, Linux arm64, Windows x64 and Apple silicon (`roc build --target=arm64glibc`, `x64mingw` or `arm64mac` builds for that target from another machine). On Linux the executable needs only the system's glibc (2.31 or newer); SDL3 and DVUI are inside it. On macOS it needs macOS 15 or newer. On Windows a console opens beside the window. On Linux arm64, screen readers do not work: AccessKit has no library for it. X11 or Wayland libraries are loaded at run time.

A release has one DVUI platform URL, `roc-boink-dvui-platform`, and the vocabulary package `roc-boink-dvui`. An app names both, with core (the release's `header-dvui.roc`):

```roc
app [Model, main] {
	pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/roc-boink-dvui-platform-HASH.tar.zst",
	core: "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/roc-boink-core-HASH.tar.zst",
	dvui: "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/roc-boink-dvui-HASH.tar.zst",
}
```

- **The window app:** `roc build app.roc`. The bundle's root is the window platform (`libhost.a`, `libSDL3.a`, `libaccesskit.a`, Zig's `libunwind.a`, the C start file and glibc stub libraries in `targets/x64glibc/`; `targets/arm64glibc/` has the same without AccessKit and `libunwind.a`). It also runs headless: `./app --boink-run`. An app that calls `GpuDevice.open!` gets its GPU host from `boink build` (or `boink dev`), not from `roc build`: see the GPU row above.
- **A command-line tool:** the same bundle has the headless platform in `headless/` (no window, no SDL, no AccessKit). `boink build --headless app.roc` builds on it: boink passes `--replace-dep <the platform URL> ${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages/<HASH>/headless/main.roc` to roc, after downloading the bundle when it is not in roc's cache yet. That roc line by hand does the same without boink. A headless counter is 2.4 MB, the window one 13.6 MB. `--headless` on another platform is an error.
- **Licenses:** `LICENSE`, `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_LICENSES.md` and `licenses/` at the bundle's root cover the code in an executable (DVUI, SDL3, stb, AccessKit with each Rust crate in `libaccesskit.a` and Rust's standard library (`licenses/rust/`), Taffy, tls-records, Zig's runtime, glibc's start files, LLVM's libunwind, the Roc builtins). Ship them with your app.
- **Tailwind:** the theme preset `packages/dvui/boink.css` that `scripts/tailwind.sh` imports (COOKBOOK.md, "Styling with Tailwind") is not in the `roc-boink-dvui` package bundle, and `tailwind.sh` does not resolve a URL: styling an app with Tailwind needs a checkout of the repository (`@import "<checkout>/packages/dvui/boink.css"`). The generated `tw.css` is plain text that the app compiles in, so the app itself builds from the URLs as any other.

```sh
scripts/release-dvui.sh build                # the hosts of both architectures, each build its own capped job
scripts/release-dvui.sh VERSION              # after scripts/release.sh VERSION: the two bundles into dist/VERSION/
scripts/release-dvui.sh check dist/VERSION   # apps on the URL from a fresh Roc cache, window and headless
scripts/package-dvui.sh app examples/dvui/notes_l3/notes.roc   # one app as a tarball
```

- **An app tarball** (`app`): `bin/<app>` (stripped; its images and fonts are inside it, no `assets/` folder ships), `share/applications/<app>.desktop`, an icon for the launcher (`APP_ICON=icon.png`, else the app's `assets/icon.png` or `assets/dot.png`), the licenses.
- `zig build dvui-release [-Ddvui]` builds only the prebuilt hosts (`zig-out/dvui-release/`).
- In this checkout the platform stays on path A (`output: Archive`, linked by `zig build`): the release script rewrites the target for the bundle.
- `scripts/package-dvui.sh smoke` (`zig build dvui-release-smoke -Ddvui`) builds and runs the examples on the two platforms of path B outside the checkout.
- `scripts/api-check.sh [REF]` checks the examples of an earlier release (a tag) against the working tree; a failure is a breaking change (bump `VERSION` in `platforms/dvui/host/main.zig`, add a CHANGELOG line).
