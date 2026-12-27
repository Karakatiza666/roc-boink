---
description: "Run a Blitz desktop app with boink dev: markup changes show with no build, code changes restart the app and keep the model."
---

`boink dev` opens your app in a window and watches its files. You see each save without a restart by hand.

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
| Code | boink builds the app and starts it again. The model and the place of the window are kept |
| Code, with a compile error | The report shows over the app. The app runs on with its last good build |

The model is kept only when the new build can read what the old one saved. After a change of the shape of the model, the app can start from `init!` again.

## A host other than the default

`boink dev --host=blitz app.roc` asks for Blitz. An app whose platform line names Blitz needs no option.

In a checkout of the repository, an app on `platforms/blitz/main.roc` uses a host that boink builds first. That needs Rust (`cargo`) and takes some minutes the first time. `--no-host-build` skips that step when the host is built.

## Without a window

`boink test app.roc` runs the `expect` lines of your modules. It needs no display and no GPU. See [Testing](/docs/boink/testing).

The dev loop of the other platforms is in [boink dev](/docs/boink/dev-mode).
