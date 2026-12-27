---
description: "Run boink dev for a web app, and learn about the server, what each kind of change does to the open page and errors."
---

`boink dev` builds your app, serves it and sends each change to the open page. It needs only `boink` and `roc`. [Dev mode](/docs/boink/dev-mode) describes what is the same on every platform.

```sh
boink dev app.roc
```

boink prints the address at once. It is `http://127.0.0.1:8788/` by default. When port 8788 is in use, boink takes the next free one, up to 8807, and reports it. To open a route first, give it after `--`, and use `--port=9000` for another port:

```sh
boink dev --port=9000 app.roc -- /about
```

A port that you name with `--port` must be free. If it is not free, the command stops with `port 9000 is already in use`.

## What a change does

| You change | The page |
|---|---|
| Markup | Takes the new markup at once. No build runs, and the model stays |
| Code | Is loaded again after a build. The model is kept when the new build can read the saved one |
| A file in `www/`, also in a subdirectory | Is loaded again, with no build |
| Something that does not compile | Shows the report in a panel. The last good build keeps running |
| The fix | Removes the panel |

A path without a file extension gets the app's page, so the [routes](/docs/web/routing) work after a reload. The server answers byte range requests for `www/` files and the program, so a `<video>` can seek.

An app with [static export](/docs/web/static-export) behaves differently: each URL gets its own HTML file, and static text has its own rules.

## Who can reach it

The server listens on `127.0.0.1` only. It answers when the `Host` header is `127.0.0.1`, `localhost` or `[::1]`, with any port, so a forwarded port of a container or of `ssh -L` works. Other names get 403, which stops another website from reading your dev server.

It sends no `Cross-Origin-Opener-Policy` or `Cross-Origin-Embedder-Policy` header. An app that needs `SharedArrayBuffer` needs these headers, so this server is not enough for it.
