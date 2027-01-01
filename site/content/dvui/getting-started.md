---
description: "Build a GPU-rendered desktop app with Boink and DVUI: what to install on Linux, Windows and macOS, and your first run."
---

A DVUI app is a native desktop program whose window and widgets are drawn on the GPU by [DVUI](https://github.com/david-vanderson/dvui). You write it as declarative `.boink` templates, with the same [model and event handlers](/docs/boink/model) as a web app. The elements are not HTML: they are `window`, `row`, `column`, `button` and so on.

## Install

You need two programs: `boink`, which compiles templates and runs the development tools, and `roc`, the Roc compiler. On Linux (x64 and arm64), Windows (x64) and macOS on Apple silicon, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.10 --roc pinned
```

Write `/boink` after the repository name, otherwise the tool is installed as `roc-boink`. The `--roc pinned` flag builds boink with the Roc version that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-31`, and put it on your `PATH`, or pass its location to a command with `--roc=<path>`. `boink new` uses `curl` to download the list of release files.

You need no Zig, no SDL and no C compiler, because the platform ships with a prebuilt host.

| System | What a DVUI app needs |
|---|---|
| Linux (x86_64 and arm64) | glibc 2.31 or newer, and the X11 or Wayland libraries of a desktop system |
| Windows (x64) | Nothing more |
| macOS (Apple silicon) | macOS 15 or newer |

On Linux the app uses Wayland when `WAYLAND_DISPLAY` is set, and X11 otherwise. On Windows a console window opens beside the app window.

## Make an app

```sh
boink new my-app --platform=dvui
cd my-app
boink dev
```

A window opens with a counter. The project has these files, and directories in `src/` for your routes and code, each with only a `.gitkeep` so that git keeps it:

| File | What it is |
|---|---|
| `src/lib/components/Counter.boink` | The model and the view. This is where you work |
| `src/app.roc` | Names the DVUI platform and the packages, and wires the view to them |
| `.gitignore` | Excludes `.boink/`, where boink keeps its generated files |

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<window title="Counter" size="320 200">
	<row pad="16" gap="8" align="center">
		<button id="dec" onclick={|_| count = count - 1}>-</button>
		<label css="font-size: 24px; font-weight: 700">{count}</label>
		<button id="inc" onclick={|_| count = count + 1}>+</button>
	</row>
</window>
```

The root element is `<window>`, and its `title` and `size` are those of the desktop window. A `<row>` lays out its children side by side, and a `<column>` stacks them vertically.

`init!` gets the program arguments as a single string, joined by newlines. `boink dev -- one two` passes them.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Add `<label>Clicks so far</label>` before the first button, and save. The window changes immediately, because a markup change needs no build.
2. Change `count + 1` to `count + 10`, and save. This is a code change, so boink rebuilds and restarts the app, and your count is preserved.

When you make a mistake, a "Build failed" window reports the error at its line in the `.boink` file. See [Dev mode](/docs/dvui/dev-mode).

For an app with URL routing, add `--routes` to `boink new`. See [Routes in a window](/docs/dvui/routes).

## Check, test and build

```sh
boink check
boink test
boink build --output=my-app
```

`check` reports type errors, `test` runs the `expect`s in your modules, then the specs of `src/specs/`, and `build` writes the executable. See [Release](/docs/dvui/release).

## Next steps

- [The DVUI lessons](/tutorial/dvui/first-window) teach one concept at a time, from the first window to a release.
- [Your first hour](/docs/dvui/first-hour) builds a todo app in five steps.
- [DVUI elements](/docs/dvui/templates) lists the elements.
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
