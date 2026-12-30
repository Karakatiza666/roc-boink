---
description: "Run a DVUI app with boink dev: markup changes show with no build, and code changes restart the app and keep the model and the window."
---

`boink dev` builds your app, opens its window, watches its files and sends each change to the running app. It needs only `boink` and `roc`, because the platform comes with a prebuilt host.

```sh
boink dev app.roc
boink dev app.roc -- one two    # arguments for the app
```

boink reads the platform from the header of `app.roc`. `--host=dvui` names it.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.

## What happens on a save

| You change | What happens |
|---|---|
| Markup | The window shows the change. No build runs, and the model stays |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink builds the app. The app starts again with its model |
| Code, with a mistake | A "Build failed" window shows the report over the app. The app continues to run with its last good build |
| The mistake, to correct it | The next good build closes the "Build failed" window |

The main window keeps its size and place after a build. On Wayland it keeps its size only.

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

When the model is not kept, the window shows "Model not kept" and the reason for 5 seconds.

## In a checkout of the repository

An app whose header names `platforms/dvui/main.roc` runs in dev mode on Linux only. boink first builds the window host, and the first build takes some minutes. `--no-host-build` uses the host of the last run. This host has no GPU.

## Without a window

`boink test app.roc` runs the `expect` lines of your modules. To click and type in a script, see [Test scripts](/docs/dvui/testing).
