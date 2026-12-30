---
description: "Keep a macOS app running without a window in sight: hidden windows, the reopen event, and apps with no Dock icon."
---

A macOS app ends when its last window closes. It keeps running in these cases:

| Case | How |
|---|---|
| A hidden window | A mounted `<window>` with `visible={Bool.False}` |
| No Dock icon | `MacBundle.dock_icon(Bool.False)` in [`Build.roc`](/docs/macos/bundle) |

## Hidden windows and reopen

A hidden window is off the screen and stays mounted. Its state, timers and tasks continue. `visible` true shows it again at its old place. `ctx.focus!` does not show a hidden window.

To hide a window on a close, give it `onclose`. The app then decides: it hides the window, and the window does not close. To show the window again, listen to `reopen`. It is a click on the Dock icon, or a second open of the running app from Finder.

<!-- with macos
Model : { shown : Bool }
-->

```boink
<window title="Watch" visible={shown} onclose={|_| shown = Bool.False}>
	<text>The watch runs while the window is hidden.</text>
	<boink:window event="reopen" on={|_| shown = Bool.True} />
</window>
```

The example is `examples/macos/stopwatch`.

| Case | Rule |
|---|---|
| Quit | A hidden window that is edited comes into sight and asks, as in [Close and Quit](/docs/macos/windows#close-and-quit) |
| Files opened from Finder | A mounted [`<boink:open>`](/docs/boink/files) gets them, also in a hidden window. With none mounted and no window in sight, the app also gets `reopen`, and the host keeps the files until a `<boink:open>` mounts |
| A toolbar | It hides with its window |
| A hidden window with a recovery sheet | The sheet of the [text that the app did not get](/docs/macos/events) moves to a window in sight |
| The main window without `onclose` closes | The app ends, also with hidden windows |

## No Dock icon

`MacBundle.dock_icon(Bool.False)` makes an app with no Dock icon, no App Switcher entry and no menu bar. The app keeps running without a window. Only a bundle has this: `boink run` and `boink dev` show the Dock icon.

## Specs

The steps `reopen` and `expect-running` are host steps: write them in `(only macos ...)`.

| Step | Meaning |
|---|---|
| `close-window` | A close of the main window. With `onclose`, the app gets it |
| `reopen` | A click on the Dock icon |
| `expect-running` | The app has not ended, and it has a window in sight or keeps running without one |

```scheme
(test "close hides the window, reopen shows it"
  (setup
    (app "examples/macos/stopwatch/app.roc" macos))
  (steps
    (close-window)
    (only macos (expect-running))
    (expect-attr (role window :name "Stopwatch") "visible" "false")
    (only macos (reopen))
    (expect-attr (role window :name "Stopwatch") "visible" "true")))
```
