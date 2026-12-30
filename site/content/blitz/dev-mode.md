---
description: "Run a Blitz desktop app with boink dev: markup changes show with no build, and code changes restart the app and keep the model."
---

`boink dev` opens your app in a window and watches its files. You see the result of each save, and you do not restart the app by hand.

```sh
boink dev app.roc
boink dev app.roc -- notes.txt    # arguments for the app
```

boink reads the platform line of `app.roc`, so you do not name the host. The released platform has dev mode in it, and you need no other tool.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.

## What happens on a save

| You change | What happens |
|---|---|
| Markup | The window shows the new markup. No build runs, and the model stays |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink builds the app and starts it again. boink keeps the model and the place of the window |
| Code, with a compile error | The error report shows over the app. The app continues with its last good build. The next good build removes the report |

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

When the model is not kept, the window shows the reason for some seconds.

## A host other than the default

`boink dev --host=blitz app.roc` selects Blitz. An app whose platform line names Blitz needs no option.

In a checkout of the repository, an app on `platforms/blitz/main.roc` uses a host that boink builds first. The host build needs Rust (`cargo`), and the first build takes some minutes. If the host is already built, `--no-host-build` skips that step.

## Without a window

`boink test app.roc` runs the `expect` lines of your modules. It needs no display and no GPU. See [Testing](/docs/boink/testing).
