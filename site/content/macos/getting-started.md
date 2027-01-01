---
description: "Build a native macOS app with AppKit windows and controls from declarative .boink templates, and see what a Mac needs for the first run."
---

A Boink app for macOS uses the native views and controls of AppKit. You write it as declarative `.boink` templates, with the same [model and event handlers](/docs/boink/model) as a web app. The elements are `vstack`, `hstack`, `text`, `button` and so on, not HTML elements, and there is no web view.

## Install

You need two programs: `boink`, which compiles templates and runs the development tools, and `roc`, the Roc compiler. On a Mac with Apple silicon, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.10 --roc pinned
```

Write `/boink` after the repository name, otherwise the tool is installed as `roc-boink`. The `--roc pinned` flag builds boink with the Roc version that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-31`, and put it on your `PATH`, or pass its location to a command with `--roc=<path>`. `boink new` uses `curl` to download the list of release files.

| You want to | You need |
|---|---|
| Build and run the app | A Mac with Apple silicon, macOS 15 or newer, `boink` and Roc |
| Only check the templates | `boink` and Roc on Linux or another system |

You do not need Xcode, because the platform ships with what the linker needs.

A macOS app can only be built on a Mac. On Linux (x64 and arm64) and Windows (x64) the same command installs `boink`, and `boink check` reports the errors there too.

## Make an app

```sh
boink new my-app --platform=macos
cd my-app
boink dev
```

A window opens with a counter. The project has these files, and directories in `src/` for your routes and code, each with only a `.gitkeep` so that git keeps it:

| File | What it is |
|---|---|
| `src/lib/components/Counter.boink` | The model and the view. This is where you work |
| `src/app.roc` | Names the macOS platform and the packages, and wires the view to them |
| `.gitignore` | Excludes `.boink/`, where boink keeps its generated files |


```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<vstack spacing={12} padding={All(20)} align={Center}>
	<text text-style={LargeTitle} design={MonospacedDigits}>{count}</text>
	<hstack spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button onclick={|_| count = 0}>Reset</button>
		<button role={Default} onclick={|_| count = count + 1}>+</button>
	</hstack>
</vstack>
```

A `vstack` stacks its children vertically, and an `hstack` lays them out side by side. `role={Default}` makes a button the default button, which the Return key presses.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Add `<text>Clicks so far</text>` before the first `<text>`, and save. The window changes immediately, because a markup change needs no build.
2. Change `count + 1` to `count + 10`, and save. This is a code change, so boink rebuilds and restarts the app, and your count is preserved.

When you make a mistake, the terminal reports the error at its line in the `.boink` file. See [Dev mode](/docs/macos/dev-mode).

## Check and build

```sh
boink check
boink test
boink build --output=my-app
```

`check` reports type errors, `test` runs the `expect`s in your modules, then the specs of `src/specs/`, and `build` writes the executable. To package it as a `.app` folder, see [Build a .app bundle](/docs/macos/bundle).

## What is not checked

The macOS platform is tested by scripts on CI machines. Nobody has manually checked the look of the menu bar, the focus rings, live window resizing or text entry through an input method.

## Next steps

- [The macOS lessons](/tutorial/macos/first-window) teach one concept at a time, from the first window to a release.
- [AppKit elements](/docs/macos/templates)
- [AppKit events](/docs/macos/events) and shortcuts
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
