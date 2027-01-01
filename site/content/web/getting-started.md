---
description: "Install boink and Roc, create a web app, see your edits apply live in the browser, and build a static site."
---

A Boink web app compiles to a single WebAssembly module, served along with a directory of static files, and `boink` builds both. You need two programs: `boink`, which compiles templates and runs the development tools, and `roc`, the Roc compiler. You need neither Node.js nor a bundler, and you write no JavaScript.

## Install

On Linux (x64 and arm64), macOS on Apple silicon and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.10 --roc pinned
```

Write `/boink` after the repository name, otherwise the tool is installed as `roc-boink`. The `--roc pinned` flag builds boink with the Roc version that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-31`, and put it on your `PATH`, or pass its location to a command with `--roc=<path>`.

## Make an app

```sh
boink new my-app
cd my-app
boink dev
```

Open the address that `boink dev` prints, which is `http://127.0.0.1:8788/` when that port is free. You see a counter with two buttons.

For an app with URL routing, run `boink new my-site --routes`. Each directory in `src/routes/` that has a `Page.boink` is then a page. See [Routing](/docs/boink/routing).

For pages that a server renders, run `boink new my-site --ssr`. It writes `src/server.roc` on basic-webserver and a `src/Build.roc` that names it, so `boink dev` runs both and `boink build` writes the server to `src/build/server`.

## Look inside

```
my-app/
  .gitignore
  src/
    app.roc
    routes/
    lib/
      components/Counter.boink
      functions/
      types/
      services/
```

The directories with no file yet have a `.gitkeep`, so git keeps them. A `routes/` with no other file does not make a routed app.

`app.roc` imports the counter by its path, `import /lib/components/Counter`, where `/` is the directory of `app.roc`. See [Components in directories](/docs/boink/boink-files#components-in-directories).

| File | What it is |
|---|---|
| `src/lib/components/Counter.boink` | The view and its data. This is where you work |
| `src/app.roc` | Names the web platform and the packages, and wires the view to them |
| `.gitignore` | Excludes `.boink/`, where boink keeps its generated files, and `dist/` |

`Counter.boink` consists of a script and one root element:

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

The elements are the standard HTML elements, with their usual attributes. An event handler attribute is `on` followed by the name of the event. Put CSS files, images and your own `index.html` in the `src/www/` directory, beside `app.roc`. See [Assets and index.html](/docs/web/assets).

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Add `<p>Clicks so far</p>` before the first button, and save. The page changes immediately, because a markup change needs no build.
2. Change `count + 1` to `count + 10`, and save. This is a code change, so boink rebuilds the app, and your count is preserved.

When you make a mistake, boink reports the error at its line in the `.boink` file. See [Dev mode](/docs/web/dev-mode).

## Check, test and build

```sh
boink check
boink test
boink build
```

`check` reports type errors, `test` runs the `expect`s in your modules, then the specs of `src/specs/`, and `build` produces a deployable site.

## Build the site

`boink build` writes the site to the `src/dist/` directory, which any static host can serve. To try it locally:

```sh
python3 -m http.server -d src/dist 8080
```

| Path | What it is |
|---|---|
| `index.html`, `404.html` | The page that loads the app |
| `_boink/` | The compiled app, the runtime, and `boot.js`, which starts them |
| Everything from `src/www/` | Your files, copied unchanged |

Except for `boot.js`, the file names in `_boink/` include a hash of their content. A browser can therefore cache these files for a long time, and a new version never mixes with an old one.

> [!NOTE]
> Your web host must serve `.js` files as `text/javascript` and `.wasm` files as `application/wasm`.

## What the browser needs

Every current browser can run an app that has no [tasks](/docs/boink/tasks), such as the counter. An app that sends HTTP requests or waits in a task needs JSPI (JavaScript Promise Integration), which lets WebAssembly suspend while JavaScript completes an async operation:

- Chrome and Edge 137 or later
- Firefox 153 or later
- Safari 27 or later, on macOS and iOS

In an older browser such an app does not start.

## Next steps

- [`.boink` files](/docs/boink/boink-files) describes what a script contains and what it exposes to other files.
- [Editors](/docs/boink/editors) sets up VS Code or Zed.
- [The tutorial](/tutorial/basics/hello) teaches one concept at a time.
- The page that `boink build` writes starts empty, and the app renders it in the browser. To have the content in the HTML before the app runs, use [static export](/docs/web/static-export) or [server rendering](/docs/web/ssr).
- [Release build](/docs/web/release) covers the build options and the headers that a host should send, and [One HTML file](/docs/web/single-file) packs the whole app into a single file that you can share.
