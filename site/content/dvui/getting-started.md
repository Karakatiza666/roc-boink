---
description: "Make a GPU-drawn desktop app with boink and DVUI: what to install on Linux, Windows and macOS, and the first run."
---

A DVUI app is a desktop program. The GPU draws its window and its widgets with [DVUI](https://github.com/david-vanderson/dvui). You write it as `.boink` templates, with the same [model and handlers](/docs/boink/model) as a web app. The elements are not HTML: they are `window`, `row`, `column`, `button` and so on.

## Install

You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. On Linux (x64 and arm64), Windows (x64) and macOS on Apple silicon, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-28`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`. `boink new` downloads the list of the release files with `curl`.

You need no Zig, no SDL and no C compiler, because the platform comes with a prebuilt host.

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
boink dev app.roc
```

A window opens with a counter. The directory has these files:

| File | What it is |
|---|---|
| `Counter.boink` | The model and the view. You work here |
| `app.roc` | Names the DVUI platform and the packages, and connects the view to them |
| `.gitignore` | Leaves out `.boink/`, where boink keeps its generated files |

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

The root element is `<window>`. Its `title` and `size` are those of the desktop window. A `<row>` puts its children side by side, and a `<column>` puts them one below the other.

`init!` gets the arguments of the program as one string, joined by newlines. `boink dev app.roc -- one two` passes them.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<label>Clicks so far</label>` before the first button, and save. The window changes at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app and starts it again. Your number is still there.

When you make a mistake, a "Build failed" window shows the error with its line in the `.boink` file. See [Dev mode](/docs/dvui/dev-mode).

For pages with URLs, add `--routes` to `boink new`. See [Routes in a window](/docs/dvui/routes).

## Check, test and build

```sh
boink check app.roc
boink test app.roc
boink build --output=my-app app.roc
```

`check` finds type errors. `test` runs the `expect` lines of your modules. `build` writes the program. See [Release](/docs/dvui/release).

## Next steps

- [The DVUI lessons](/tutorial/dvui/first-window) teach one idea at a time, from the first window to a release.
- [Your first hour](/docs/dvui/first-hour) builds a todo app in five steps.
- [DVUI elements](/docs/dvui/templates) lists the elements.
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
