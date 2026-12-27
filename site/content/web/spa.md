---
description: "Learn how a Boink single-page app starts in the browser, what it gets at the start, and what happens after a crash."
---

A single-page app is the normal web app of Boink. The server sends an almost empty page, and the program draws everything in the browser. It needs no server of your own, so any static file host can serve it. To have text in the page before the program runs, use [static export](/docs/web/static-export) or [server rendering](/docs/web/ssr).

## How it starts

1. The browser loads `index.html`, which has an element with `id="app"`.
2. The script `_boink/boot.js` loads the program and mounts it in that element.
3. `init!` runs and gives the first [model](/docs/boink/model).

The first argument of `init!` is the **flags**, one string. In a routed app it contains the URL without the base path, and the place in the history. [routing](/docs/boink/routing) reads the flags for you. In an app without routes it is empty. To read the address in such an app, call `ctx.current_url!` on the [context](/docs/boink/ctx).

```boink Start.boink
<script lang="roc">
import core.Ctx

Model : { url : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.current_url!(|u| |_| { url: u })
	{ url: "" }
}
</script>

<p>This page is at {url}</p>
```

## After a crash

A crash in Roc, such as `crash` or an overflow, outside a task ends the running program. The page then starts a fresh one and runs `init!` again. The model is lost. Keep what must survive in [storage](/docs/web/storage) or on a server.

The page restarts at most 3 times. After that it stays as it is, and reports the error to the console, or to your `onFatal` function. A crash inside a task ends that task only.

## Your own page

`boink build` writes the page and the script that starts the app. To mount an app in a page that is not from boink, add an `id="app"` element and the boot script of the site:

```html
<div id="app"></div>
<script type="module" src="https://example.com/docs/_boink/boot.js"></script>
```

If the page is on another origin, the server of `_boink/` must allow it with CORS.

You can also call `mount` of the runtime yourself, where `root` is the element:

```js
const app = await mount({ wasm: './app.wasm', root, check: false, restarts: 3, onFatal: showSorryPage });
```

An app that uses the router, pointer events, HTTP streams or storage locks needs add-ons of the runtime, which you pass as the option `addons`. The site of `boink build` does this for you, so prefer its `boot.js`.

## Browsers

An app with no [tasks](/docs/boink/tasks) runs in every current browser. An app with tasks needs JSPI: Chrome or Edge 137, Firefox 153, Safari 27, or later. In an older browser such an app does not start.
