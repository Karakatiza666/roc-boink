---
description: "Serve the site of a single-page app from a Roc server built with basic-webserver."
---

A static host is enough for most apps. Use a Roc server when you want your own API beside the app, or control of every answer. The server below renders nothing: it serves the files that `boink build` wrote. For HTML made by the server, see [server rendering](/docs/web/ssr).

[examples/spa](https://github.com/Karakatiza666/roc-boink/tree/master/examples/spa) has a routed client and a [basic-webserver](https://github.com/roc-lang/basic-webserver) app (version 0.22.0). In a checkout of roc-boink:

```sh
scripts/spa.sh build
scripts/spa.sh serve release 8080
```

## What the server does

It reads `dist/index.html` once at start, and serves `dist/_boink/`. It does not need the hashed file names, because they are in the page and in `boot.js`.

| Request | Answer |
|---|---|
| `/_boink/boot.js` | The file, with `no-cache` |
| Other files in `/_boink/` | The file, cached for a year |
| A path whose last part has no dot, such as `/a/b` | `index.html`, so a reload of a route works |
| Any other path | 404 |
| A method other than `GET` or `HEAD` | 405 |

A route whose last part has a dot, such as `/users/a.b`, gets 404. Change `route` in `server/main.roc` if your paths have dots. Files of `www/`, such as images, are in `dist/` but not under `_boink/`, so add a static mount for them. The server can also send the [Content Security Policy](/docs/web/release#content-security-policy) as a header.

## Run it

| Variable | Meaning | Default |
|---|---|---|
| `BOINK_WWW` | The directory that `boink build` wrote | `dist` |
| `HOST` | The address to listen on. In a container, use `0.0.0.0` | `127.0.0.1` |
| `PORT` | The port | `8080` |

Put a reverse proxy in front of the server for TLS. A basic-webserver release is built for one Roc nightly, so keep your Roc version and the platform URL of the server together.
