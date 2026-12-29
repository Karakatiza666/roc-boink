---
description: "Run boink dev for a web app, and learn about the server, what each kind of change does to the open page and errors."
---

`boink dev` builds your app, serves it and sends each change to the open page. It needs only `boink` and `roc`.

```sh
boink dev app.roc
```

boink prints the address at once. It is `http://127.0.0.1:8788/` by default. When port 8788 is in use, boink takes the next free one, up to 8807, and reports it. To open a route first, give it after `--`, and use `--port=9000` for another port:

```sh
boink dev --port=9000 app.roc -- /about
```

A port that you name with `--port` must be free. If it is not free, the command stops with `port 9000 is already in use`.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.

## What a change does

| You change | The page |
|---|---|
| Markup | Takes the new markup at once. No build runs, and the model stays |
| Code | Is loaded again after a build, with its model |
| A file in `www/`, also in a subdirectory | Is loaded again, with no build |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | Takes it as markup |
| Something that does not compile | Shows the report in a panel. The last good build keeps running |
| The fix | Removes the panel |

A path without a file extension gets the app's page, so the [routes](/docs/web/routing) work after a reload. The server answers byte range requests for `www/` files and the program, so a `<video>` can seek.

An app with [static export](/docs/web/static-export) behaves differently: each URL gets its own HTML file, and static text has its own rules.

## How the model is kept

After a code change the app gets the model that it had. boink saves the model as JSON text and reads it back after the build. When the new build cannot read the text, for example because a field has another name, the app starts with the model of `init!`.

To save or read the model in your own way, write `keep` in `app.roc` and give it to `main`. This is what boink does without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model of `init!`. With it you can keep only a part of the old model. A model with a type that has no JSON form needs its own `keep`, and boink names that type. A release build ignores `keep`.

When the model is not kept, the page shows a notice with the reason.

## Who can reach it

The server listens on `127.0.0.1` only. It answers when the `Host` header is `127.0.0.1`, `localhost` or `[::1]`, with any port, so a forwarded port of a container or of `ssh -L` works. Other names get 403, which stops another website from reading your dev server.

It sends no `Cross-Origin-Opener-Policy` or `Cross-Origin-Embedder-Policy` header. An app that needs `SharedArrayBuffer` needs these headers, so this server is not enough for it.
