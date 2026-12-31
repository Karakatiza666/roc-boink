---
description: "Run a Blitz desktop app with boink dev: markup changes apply with no build, and code changes restart the app with its model preserved."
---

`boink dev` opens your app in a window and watches its files. You see the result of each save without restarting the app by hand.

```sh
boink dev app.roc
boink dev app.roc -- notes.txt    # arguments for the app
```

boink reads the platform from the header of `app.roc`, so you do not have to name the host. The released platform includes dev mode, and you need no other tool.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows errors as you type.

## What happens on a save

| You change | What happens |
|---|---|
| Markup | The window shows the new markup. No build runs, and the model is preserved |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink rebuilds and restarts the app, preserving the model and the window position |
| Code, with a compile error | The error report is shown over the app, which keeps running its last good build. The next successful build removes the report |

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

When the model cannot be restored, the window shows the reason for a few seconds.

## A host other than the default

`boink dev --host=blitz app.roc` selects Blitz. An app whose header already names the Blitz platform needs no option.

In a checkout of the repository, an app on `platforms/blitz/main.roc` uses a host that boink builds first. The host build needs Rust (`cargo`), and the first build takes a few minutes. If the host is already built, `--no-host-build` skips that step.

## Without a window

`boink test app.roc` runs the `expect`s in your modules, then the specs of `specs/` on the spec driver of Blitz. It needs no display and no GPU. See [Testing](/docs/boink/testing).
