---
description: "A server renders each page as HTML, and the browser reuses the nodes that the server sent."
---

With server rendering, a Roc server writes the HTML of a page for each request. The browser shows it at once, then loads the program, which **hydrates** the page. Hydration means that the program reuses the server's elements instead of making new ones.

Use it when a page depends on the request or on data that changes. For pages that are known when you build, [static export](/docs/web/static-export) needs no server.

## How it works

The view is a pure function of the model, so the server can run the same code as the browser. A routed app gives the server its `Route` and `Routes` modules.

The server and the browser must start from the same **flags**, one string with the URL, the history index and any data that the server adds. The server builds the model from that string, renders it and puts the string into the page:

```roc server.roc
model = Routes.start(flags)
body = Html.render(Routes.view, model)
```

The server also calls `Html.title_of` and `Html.head_of`, for the `<title>` and the tags of [`<boink:head>`](/docs/web/boink-head). The page has the flags in a `<script type="application/json" id="boink-flags">` element, which the script that starts the app reads before hydration.

Because the server runs the router, it can also answer with the right status: 404 for the not-found page, and a redirect for a guarded page.

## Start one

```sh
boink new my-app --ssr
cd my-app
boink dev app.roc
```

`--ssr` writes a routed app, a `src/server.roc` on basic-webserver that renders each page with `Ssr` of the `html` package, and a `src/Build.roc` that names the server. `boink dev` runs the client and the server, and `boink build` writes the server to `src/build/server`. See [Your own server](/docs/web/app-server).

## The example

[examples/ssr](https://github.com/Karakatiza666/roc-boink/tree/master/examples/ssr) is a routed app with a [basic-webserver](https://github.com/roc-lang/basic-webserver) server. In a checkout of roc-boink:

```sh
scripts/ssr.sh build release
scripts/ssr.sh serve release 8080
curl -s 'http://127.0.0.1:8080/items/3?name=Ada'
```

## Rules for a page that hydrates

- `init` is pure and takes only the flags. Start effects in the client's `init!`, and return the same model.
- The element with `id="app"` contains only the rendered HTML, with no whitespace.
- Use valid HTML nesting. The browser changes invalid nesting, and boink warns about it, for example `TABLE CONTENT`.
- Escape what you put into the page yourself. `Html.render` escapes text and attributes, but you must escape the title and the flags. The example shows how.

Where the server's HTML differs from the view, hydration repairs only that part. It keeps what the user typed before the program started, except in a part that it had to repair.

A server render shows the pending part of an `{#await}`. The browser starts the task after hydration.

The complete rules are in the recipe [SSR with hydration](https://github.com/Karakatiza666/roc-boink/blob/master/docs/RECIPES.md#3-ssr-with-hydration).
