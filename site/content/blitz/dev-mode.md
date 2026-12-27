---
description: "Run a Blitz desktop app with boink dev: markup changes show with no build, and code changes restart the app and keep the model."
---

`boink dev` opens your app in a window and watches its files. You see the result of each save, and you do not restart the app by hand.

```sh
boink dev app.roc
```

boink reads the platform line of `app.roc`, so you do not name the host. The released platform has dev mode in it, and you need no other tool. Give the app's own arguments after `--`:

```sh
boink dev app.roc -- notes.txt
```

## What happens on a save

| You change | What happens |
|---|---|
| Markup | The window shows the new markup. No build runs, and the model stays |
| Code | boink builds the app and starts it again. boink keeps the model and the place of the window |
| Code, with a compile error | The error report shows over the app. The app continues with its last good build |

The model is kept only when the new build can read what the old one saved. After a change of the shape of the model, the app can start from `init!` again.

## A host other than the default

`boink dev --host=blitz app.roc` selects Blitz. An app whose platform line names Blitz needs no option.

In a checkout of the repository, an app on `platforms/blitz/main.roc` uses a host that boink builds first. The host build needs Rust (`cargo`), and the first build takes some minutes. If the host is already built, `--no-host-build` skips that step.

## Without a window

`boink test app.roc` runs the `expect` lines of your modules. It needs no display and no GPU. See [Testing](/docs/boink/testing).

For dev mode on the other platforms, see [boink dev](/docs/boink/dev-mode).
