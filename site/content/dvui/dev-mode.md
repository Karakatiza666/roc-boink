---
description: "Run a DVUI app with boink dev: markup changes apply with no build, and code changes restart the app with its model and window preserved."
---

`boink dev` builds your app, opens its window, watches its files and pushes every change to the running app. It needs only `boink` and `roc`, because the platform ships with a prebuilt host.

```sh
boink dev app.roc
boink dev app.roc -- one two    # arguments for the app
```

boink reads the platform from the header of `app.roc`, and `--host=dvui` names it explicitly.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows errors as you type.

## What happens on a save

| You change | What happens |
|---|---|
| Markup | The window shows the change. No build runs, and the model is preserved |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink rebuilds the app, which restarts with its model restored |
| Code, with a mistake | A "Build failed" window shows the report over the app, which keeps running its last good build |
| The fix for the mistake | The next successful build closes the "Build failed" window |

The main window keeps its size and position across a rebuild. On Wayland it keeps only its size.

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

When the model cannot be restored, the window shows "Model not kept" and the reason for 5 seconds.

## In a checkout of the repository

An app whose header names `platforms/dvui/main.roc` runs in dev mode on Linux only. boink first builds the window host, and the first build takes a few minutes. `--no-host-build` reuses the host of the last run. This host has no GPU.

## Without a window

`boink test app.roc` runs the `expect`s in your modules. To script clicks and typing, see [Test scripts](/docs/dvui/testing).
