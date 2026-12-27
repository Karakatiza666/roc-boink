---
description: "Make a GPU-drawn desktop app with boink and DVUI: what to install on Linux, Windows and macOS, and the first run."
---

A DVUI app is a desktop program. The GPU draws its window and its widgets with [DVUI](https://github.com/david-vanderson/dvui). You write it as `.boink` templates, with the same [model and handlers](/docs/boink/model) as a web app. The elements are not HTML: they are `window`, `row`, `column`, `button` and so on.

## What you need

You need `boink` and the Roc compiler. [Getting started](/docs/boink/getting-started#install) shows how to install both. `boink new` downloads the list of the release files with `curl`. You need no Zig, no SDL and no C compiler, because the platform comes with a prebuilt host.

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

A window opens with a counter. The directory has two files that matter:

| File | What it is |
|---|---|
| `Counter.boink` | The model and the view. You work here |
| `app.roc` | Names the DVUI platform and the packages, and connects the view to them |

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

Keep `boink dev` running and edit `Counter.boink`.

| What you change | What happens |
|---|---|
| Markup | The window shows the change at once. There is no build |
| Code | boink builds the app. The app starts again and keeps its model |
| Code with a mistake | A "Build failed" window shows the report. The app continues to run with its last good build |
| The shape of `Model` | The app starts fresh and shows "Model not kept" for some seconds |

The main window keeps its size and place after a build. On Wayland it keeps its size only.

For pages with URLs, add `--routes` to `boink new`. See [Routes in a window](/docs/dvui/routes).

## Next steps

- [The DVUI lessons](/tutorial/dvui/first-window) teach one idea at a time, from the first window to a release.
- [Your first hour](/docs/dvui/first-hour) builds a todo app in five steps.
- [Templates on DVUI](/docs/dvui/templates) lists the elements.
- [Release](/docs/dvui/release) makes the program that you give to others.
