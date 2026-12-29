---
description: Install boink and Roc, make a first app, and see an edit appear in the browser.
---

You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. For a web app that is all. You do not need Node.js.

## Install

On Linux (x64 and arm64), macOS on Apple silicon and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-28`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`.

## Make an app

```sh
boink new my-app
cd my-app
boink dev app.roc
```

Open the address that `boink dev` prints. It is `http://127.0.0.1:8788/` when that port is free. You see a counter with two buttons.

> [!NOTE]
> An app that waits for something, such as an HTTP request, needs a browser with JSPI (JavaScript Promise Integration): Chrome or Edge 137, Firefox 153, Safari 27, or later. The counter works in older browsers too.

## Look inside

| File | What it is |
|---|---|
| `Counter.boink` | The view and its data. You work here |
| `app.roc` | Names the platform and the packages, and connects the view to them |
| `.gitignore` | Leaves out `.boink/`, where boink keeps its generated files, and `dist/` |

`Counter.boink` has a script and one root element:

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<div class="counter">
	<button class="dec" onclick={|_| count = count - 1}>-</button>
	<b>{count}</b>
	<button class="inc" onclick={|_| count = count + 1}>+</button>
</div>
```

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<p>Clicks so far</p>` before the first button, and save. The page changes at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app again. Your number is still there.

When you make a mistake, boink shows the error with its line in the `.boink` file.

## Check, test and build

```sh
boink check app.roc
boink test app.roc
boink build app.roc
```

`check` finds type errors. `test` runs the `expect` lines of your modules. `build` writes a site into `dist/` that any static host can serve.

For a desktop app or a phone app, name the platform when you start:

```sh
boink new my-window --platform=blitz
```

The other names are `web`, `dvui`, `macos`, `android` and `ios`.

## Next steps

- [`.boink` files](/docs/boink/boink-files) describes what a script contains and what other files can use.
- [Editors](/docs/boink/editors) sets up VS Code or Zed.
- [Web](/docs/web/getting-started) describes the files in the build of a web app.
