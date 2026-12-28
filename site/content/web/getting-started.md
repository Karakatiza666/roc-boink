---
description: "Install boink and Roc, make a web app, see an edit appear in the browser, and build the site."
---

A web app of Boink is one WebAssembly program and a directory of static files. `boink` makes both. You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. You do not need Node.js or a bundler, and there is no JavaScript to write.

## Install

On Linux (x64 and arm64), macOS on Apple silicon and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-16`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`.

## Make an app

```sh
boink new my-app
cd my-app
boink dev app.roc
```

Open the address that `boink dev` prints. It is `http://127.0.0.1:8788/` when that port is free. You see a counter with two buttons.

For an app with URLs, write `boink new my-site --routes`. Then each directory in `routes/` with a `Page.boink` is a page. See [Routing](/docs/boink/routing).

## Look inside

| File | What it is |
|---|---|
| `Counter.boink` | The view and its data. You work here |
| `app.roc` | Names the web platform and the packages, and connects the view to them |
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

The elements are the HTML elements, with their usual attributes. A handler is `on` and the name of the event. Put CSS files, images and your own `index.html` in the directory `www/` beside `app.roc`. See [Assets and index.html](/docs/web/assets).

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<p>Clicks so far</p>` before the first button, and save. The page changes at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app again. Your number is still there.

When you make a mistake, boink shows the error with its line in the `.boink` file. See [Dev mode](/docs/web/dev-mode).

## Check, test and build

```sh
boink check app.roc
boink test app.roc
boink build app.roc
```

`check` finds type errors. `test` runs the `expect` lines of your modules. `build` writes a site.

## Build the site

`boink build` writes the directory `dist/`, which any static host can serve. To try it:

```sh
python3 -m http.server -d dist 8080
```

| Path | What it is |
|---|---|
| `index.html`, `404.html` | The page that starts the app |
| `_boink/` | The program, the runtime and `boot.js`, which starts them |
| Everything from `www/` | Your files, as they are |

The names in `_boink/` carry a hash of the content, except `boot.js`. So a browser may keep these files for a long time, and a new version never mixes with an old one.

> [!NOTE]
> Your web host must send `.js` files as `text/javascript` and `.wasm` files as `application/wasm`.

## What the browser needs

Every current browser can run an app that has no [tasks](/docs/boink/tasks), such as the counter. An app that sends HTTP or waits in a task needs JSPI (JavaScript Promise Integration), a way for WebAssembly to wait for JavaScript:

- Chrome and Edge 137 or later
- Firefox 153 or later
- Safari 27 or later, on macOS and iOS

In an older browser such an app does not start.

## Next steps

- [`.boink` files](/docs/boink/boink-files) describes what a script contains and what other files can use.
- [Editors](/docs/boink/editors) sets up VS Code or Zed.
- [The tutorial](/tutorial/basics/hello) teaches one idea at a time.
- The page that `boink build` writes starts empty, and the program draws it in the browser. To have the text there before the program runs, use [static export](/docs/web/static-export) or [server rendering](/docs/web/ssr).
- [Release build](/docs/web/release) has the options of a build and the headers of a host, and [One HTML file](/docs/web/single-file) puts the whole app in a file that you can send.
