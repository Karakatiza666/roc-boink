---
description: See what boink new, dev and build make for a WebAssembly web app of Boink, and what the browser needs.
---

A web app of Boink is one WebAssembly program and a directory of static files. boink makes both. There is no JavaScript to write and no bundler to set up.

If you do not have boink, [install it first](/docs/boink/getting-started#install).

## A page or a site

`boink new` makes a web app when you name no platform. Choose one of two forms:

| Command | What you get |
|---|---|
| `boink new my-app` | One page, `Counter.boink` |
| `boink new my-site --routes` | An app with URLs: each directory in `routes/` with a `Page.boink` is a page |

Both have an `app.roc`, which names the web platform. Start either with the dev server:

```sh
boink dev app.roc
```

It builds the app, serves it on `http://127.0.0.1:8788/` (or the next free port, which it prints) and updates the page after each save. Choose another port with `--port=9000`.

## HTML in a template

The elements are the HTML elements, with their usual attributes. A handler is `on` and the name of the event, and gets a typed event. `bind:value` keeps a field of the model and an input the same:

```boink Greeting.boink
<script lang="roc">
Model : { name : Str }

init! = |_args, _ctx| { name: "" }
</script>

<main>
	<label>Your name <input bind:value={name} /></label>
	{#if name != ""}<p>Hello, {name}!</p>{/if}
	<button onclick={|_| name = ""}>Clear</button>
</main>
```

Put CSS files, images and your own `index.html` in the directory `www/` beside `app.roc`. See [Assets and your own shell](/docs/web/assets).

## Build the site

```sh
boink build app.roc
python3 -m http.server -d dist 8080
```

`boink build` writes the directory `dist/`:

| Path | What it is |
|---|---|
| `index.html`, `404.html` | The page that starts the app |
| `_boink/` | The program, the runtime and `boot.js`, which starts them |
| Everything from `www/` | Your files, as they are |

The names in `_boink/` carry a hash of the content, except `boot.js`. So a browser may keep these files for a long time, and a new version never mixes with an old one.

> [!NOTE]
> Your web host must send `.js` files as `text/javascript` and `.wasm` files as `application/wasm`.

## What the browser needs

Every current browser can run an app that has no [tasks](/docs/boink/tasks). An app that sends HTTP or waits in a task needs JSPI, a way for WebAssembly to wait for JavaScript:

- Chrome and Edge 137 or later
- Firefox 153 or later
- Safari 27 or later, on macOS and iOS

In an older browser such an app does not start.

## Other ways to deliver it

The page that `boink build` writes starts empty, and the program draws it in the browser. If the text must be there before the program runs, choose another way:

- [Server rendering](/docs/web/ssr): a server writes each page, and the program in the browser reuses its elements.
- [Release build](/docs/web/release): the options of a build and the headers of a host.
- [One HTML file](/docs/web/single-file): the whole app in a file that you can send.
