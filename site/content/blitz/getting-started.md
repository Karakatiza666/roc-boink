---
description: "Make a desktop app with Boink on Blitz, which draws HTML and CSS in a native window: what to install, your first window and the differences from the web."
---

On Blitz your app is a native program with its own window. You write the same `.boink` templates, HTML elements and CSS as for the web. [Blitz](https://github.com/DioxusLabs/blitz) draws them. There is no browser and no WebAssembly.

## Install

You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. On Linux (x64 and arm64) and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-28`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`. `boink new` downloads the list of the release files with `curl`.

A window also needs a graphics driver:

| System | Released platform | A window also needs |
|---|---|---|
| Linux, x86_64 or AArch64, glibc 2.31 or newer | Yes | A Vulkan driver |
| Windows, x86_64 | Yes | A driver with Direct3D 12 or Vulkan |
| macOS | No. It builds only from a checkout of the repository | Metal |

## Make an app

```sh
boink new my-window --platform=blitz
cd my-window
boink dev app.roc
```

A window opens with a counter. The directory has these files:

| File | What it is |
|---|---|
| `Counter.boink` | The view and its data. You work here |
| `app.roc` | Names the Blitz platform and the packages, and connects the view to them |
| `.gitignore` | Leaves out `.boink/`, where boink keeps its generated files |

You write the view as you write a web page:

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

The first argument of `init!` contains the arguments of the command line, one on each line. For an app with pages, add `--routes` to `boink new`. See [Routing](/docs/boink/routing).

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<boink:title>Counter: {count}</boink:title>` before the first button, and save. The window gets a [title](/docs/boink/boink-title) at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app and starts it again. Your number is still there.

When you make a mistake, boink shows the error with its line in the `.boink` file. See [Dev mode](/docs/blitz/dev-mode).

## Check, test and build

```sh
boink check app.roc
boink test app.roc
boink build --output=my-window app.roc
```

`check` finds type errors. `test` runs the `expect` lines of your modules, and needs no display. `build` writes the program. To give it to other people, see [Release bundle](/docs/blitz/release).

## What differs from the web

The template stays the same, but the environment around the page differs:

| On the web | On Blitz |
|---|---|
| An address bar and history | None. A [routed app](/docs/boink/routing) works, and draws its own Back button |
| A link inside the app, `href="/about"`, opens a page | In a routed app it opens the page. With no routes it opens nothing, so keep the current place in the model |
| A link to another site | `http`, `https` and `mailto` open in the user's browser or mail program. Other schemes open nothing |
| `<boink:port>` connects to JavaScript | Only the router's port `boink.nav`. Another name is the compile error `SUBSCRIPTION` |
| `<boink:head>` writes tags for search engines | Accepted, and nothing happens |
| A page has no access to files and programs | The app can [use them](/docs/blitz/system) |
| Images load from a URL | Images are [compiled into the app](/docs/blitz/html-css#images-and-fonts) |

## Next steps

- [The Blitz lessons](/tutorial/blitz/first-window) teach one idea at a time, from the first window to a release.
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
- [HTML elements](/docs/blitz/html-css) and [CSS](/docs/blitz/css)
- [Form fields](/docs/blitz/form-fields), [Modal dialogs](/docs/blitz/dialogs) and [Keyboard](/docs/blitz/keyboard)
