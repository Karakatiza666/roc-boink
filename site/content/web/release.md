---
description: "See what boink build does for a web app, how to set the output directory and base path, and which headers a host should send."
---

`boink build` of a web app writes a site that any static file server can serve. It builds the program for size: `--target=wasm32 --opt=size` and a stack of 1 MiB, unless you give these options yourself. [Getting started](/docs/web/getting-started#build-the-site) lists the files of the site.

```sh
boink build app.roc
```

## Choose the output directory

A file `Build.roc` beside `app.roc` changes the output:

```roc Build.roc
build : Build
build = Build.{ web: Web.site("public").base("/docs") }
```

| Call | Meaning |
|---|---|
| `Web.site(dir)` | A directory, `dist` by default |
| `.base("/docs")` | The path that the app is served under. It starts with `/` and has no `/` at its end |
| `.urls(Hash)` | URLs such as `#/posts/3`, for a host that cannot rewrite |
| `.export({})` | An HTML file with the text for each page: [static export](/docs/web/static-export) |
| `Web.single(file)` | [One HTML file](/docs/web/single-file) instead of a site |

The directory must be inside the app's directory, and not inside `www/`, `routes/` or `.boink/` (error `WEB PATH`). A build removes only the files that the last build wrote there.

An app with no `routes/` at base `/` has relative URLs, so its site works under any path. A routed app, or one with a base, has absolute URLs.

## Cache and file types

The names in `_boink/` carry a hash of their content. `boot.js` and the pages keep their names.

| Files | `Cache-Control` |
|---|---|
| `_boink/*` except `boot.js` | `public, max-age=31536000, immutable` |
| `boot.js` and the HTML pages | `no-cache` |

For hosts that read `_headers` or `.htaccess`, boink writes these rules. See [Deploying routes](/docs/web/deploy). A server must send `.js` files as `text/javascript` and `.wasm` files as `application/wasm`.

## Content Security Policy

Each page that boink writes has a policy in a `<meta>` tag:

```html
<meta http-equiv="Content-Security-Policy" content="script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'">
```

No inline script runs. `'wasm-unsafe-eval'` lets the browser compile the program. An app with [worker jobs](/docs/boink/gpu) also gets `worker-src blob:`. If your own `www/index.html` has a policy, boink adds none.

A routed app has one inline style, `display: contents`, on the element around the root layout. A policy that limits styles (`style-src` without `'unsafe-inline'`, or `default-src 'self'`) blocks it. Add this to the policy:

```text
style-src-attr 'unsafe-hashes' 'sha256-tcbDxjMo+xKqM21aCGYbs/QAJqB7yUXC06oPWDapBgc='
```

## Only the program

A script that makes its own page can build only the program, and write the site from that file later:

```sh
boink build --output=app.wasm app.roc
boink site --wasm=app.wasm app.roc
```

To start the app from your own page, see [SPA on the web platform](/docs/web/spa#your-own-page).
