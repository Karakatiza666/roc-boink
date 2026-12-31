---
description: "Run boink dev for a web app: the dev server, how each kind of change updates the open page, and how errors are shown."
---

`boink dev` builds your app, serves it and pushes every change to the open page. It needs only `boink` and `roc`.

```sh
boink dev app.roc
```

boink prints the address immediately, `http://127.0.0.1:8788/` by default. When port 8788 is in use, boink takes the next free one, up to 8807, and prints it. To open a specific route first, pass it after `--`, and use `--port=9000` to choose another port:

```sh
boink dev --port=9000 app.roc -- /about
```

A port that you choose with `--port` must be free, otherwise the command stops with `port 9000 is already in use`.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows errors as you type.

## What a change does

| You change | The page |
|---|---|
| Markup | Applies the new markup immediately. No build runs, and the model is preserved |
| Code | Reloads after a rebuild, with its model restored |
| A file in `www/`, including subdirectories | Reloads, with no build |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | Applies it like a markup change |
| Something that does not compile | Shows the error report in an overlay panel, while the last good build keeps running |
| The fix | Removes the panel |

A path without a file extension is served the app's page, so [routes](/docs/web/routing) keep working after a reload. The server answers byte range requests for `www/` files and the compiled app, so a `<video>` can seek.

An app whose `Build.roc` names a server runs it behind the dev server: see [Your own server](/docs/web/app-server#in-dev-mode). An app with [static export](/docs/web/static-export) behaves differently: each URL gets its own HTML file, and static text follows its own rules.

## How the model is kept

After a code change, boink restores the model that the app had: it serializes the model to JSON before the rebuild and parses it back afterwards. If the new build cannot parse it, for example because a field was renamed, the app starts with the model that `init!` returns.

To serialize the model your own way, define `keep` in `app.roc` and pass it to `main`. This is the default behavior without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model that `init!` returns, so you can restore only a part of the old model. A model that contains a type with no JSON representation needs its own `keep`, and boink names that type. Release builds ignore `keep`.

When the model cannot be restored, the page shows a notice with the reason.

## Who can reach it

The server listens on `127.0.0.1` only. It accepts requests whose `Host` header is `127.0.0.1`, `localhost` or `[::1]`, with any port, so a forwarded port from a container or `ssh -L` works. Any other host name gets a 403, which prevents other websites from reading your dev server.

The server sends no `Cross-Origin-Opener-Policy` or `Cross-Origin-Embedder-Policy` header. An app that uses `SharedArrayBuffer` needs these headers, so this server is not sufficient for it.
