---
description: "Make a native macOS app from .boink templates with AppKit windows and controls, and see what a Mac needs for the first run."
---

A Boink app for macOS uses the views and controls of AppKit. You write it as `.boink` templates, with the same [model and handlers](/docs/boink/model) as a web app. The elements are `vstack`, `hstack`, `text`, `button` and so on. They are not HTML elements. There is no web view.

## Install

You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. On a Mac with Apple silicon, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-28`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`. `boink new` downloads the list of the release files with `curl`.

| You want to | You need |
|---|---|
| Build and run the app | A Mac with Apple silicon, macOS 15 or newer, `boink` and Roc |
| Only check the templates | `boink` and Roc on Linux or another system |

You do not need Xcode, because the platform has what the linker needs.

A macOS app is built only on a Mac. On Linux (x64 and arm64) and Windows (x64), the same command installs `boink`, and `boink check app.roc` finds the errors.

## Make an app

```sh
boink new my-app --platform=macos
cd my-app
boink dev app.roc
```

A window opens with a counter. The directory has these files:

| File | What it is |
|---|---|
| `Counter.boink` | The model and the view. You work here |
| `app.roc` | Names the macOS platform and the packages, and connects the view to them |
| `.gitignore` | Leaves out `.boink/`, where boink keeps its generated files |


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

A `vstack` puts its children one below the other, and an `hstack` puts them side by side. `role={Default}` makes a button the default, which the Return key presses.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<text>Clicks so far</text>` before the first `<text>`, and save. The window changes at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app and starts it again. Your number is still there.

When you make a mistake, the terminal shows the error with its line in the `.boink` file. See [Dev mode](/docs/macos/dev-mode).

## Check and build

```sh
boink check app.roc
boink test app.roc
boink build --output=my-app app.roc
```

`check` finds type errors. `test` runs the `expect` lines of your modules. `build` writes the program. To make a `.app` folder from it, see [Build a .app bundle](/docs/macos/bundle).

## What is not checked

The macOS platform is tested by scripts on build machines. Nobody has checked the look of the menu bar, the focus rings, the live resize of a window or input with an input method by hand.

## Next steps

- [The macOS lessons](/tutorial/macos/first-window) teach one idea at a time, from the first window to a release.
- [AppKit elements](/docs/macos/templates)
- [AppKit events](/docs/macos/events) and shortcuts
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
