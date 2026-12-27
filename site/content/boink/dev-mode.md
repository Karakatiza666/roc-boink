---
description: "boink dev builds the app, watches its files, sends each change to the running app and keeps the model."
---

`boink dev` builds your app, starts it, watches its files and sends each change to the running app.

```sh
boink dev app.roc
boink dev app.roc -- /about    # arguments for the app
```

| What you change | What happens |
|---|---|
| The markup of a template | The new markup shows. No build runs, and the model stays |
| Code | boink builds, and the app loads or starts again with its model |
| A file that does not compile | A report appears over the app, which keeps running the last good build. The next good build removes the report |

A change of text in a file that a [plugin](/docs/boink/plugins) claims, such as Markdown prose, is also a markup change.

## The model is kept

After a code change the app gets the model that it had. Boink saves it as text and reads it back after the build. When the shape of the model changed so much that the text cannot be read, the app starts with a new model. You can decide how the model is saved and read with `keep` in `main`:

```roc
keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

`keep` matters only in `boink dev`. A release build ignores it.

## Each platform

The platform comes from the header of `app.roc`, or you name it with `--host`.

| Platform | Command | Notes |
|---|---|---|
| Web | `boink dev app.roc` | Serves on `http://127.0.0.1:8788/`, or on the next free port. See [Dev mode on the web](/docs/web/dev-mode) |
| Blitz | `boink dev --host=blitz app.roc` | See [Dev mode on Blitz](/docs/blitz/dev-mode) |
| DVUI | `boink dev --host=dvui app.roc` | The window keeps its size and place |
| macOS | `boink dev --host=macos app.roc` | See [Dev mode on macOS](/docs/macos/dev-mode) |
| Android | `boink dev --host=android app.roc` | A phone or an emulator. See [Run in dev mode](/docs/mobile/dev-mode) |
| iOS | `boink dev --host=ios app.roc` | The simulator only, on a Mac with Xcode |

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.
