---
description: "A macOS app in the menu bar and the Dock: status items, the Dock badge and progress, hidden windows, the reopen event, and apps with no Dock icon."
---

A macOS app ends when its last window closes. It keeps running in these cases:

| Case | How |
|---|---|
| A hidden window | A mounted `<window>` with `visible={Bool.False}` |
| A status item | A mounted `<status-item>` |
| No Dock icon | `MacBundle.dock_icon(Bool.False)` in [`Build.roc`](/docs/macos/bundle) |

## Status items

A `<status-item>` is an item in the menu bar. It has no view in a window, and it is there while it is mounted. It works for the whole app, so it can be outside every window.

<!-- with macos
Model : { running : Bool, elapsed : Str }
-->

```boink
<status-item key="watch" icon={Symbol("stopwatch")} title={elapsed} aria-label="Stopwatch">
	<menu-item enabled={!running} onclick={|_| running = Bool.True}>Start</menu-item>
	<menu-item enabled={running} onclick={|_| running = Bool.False}>Stop</menu-item>
	<divider />
	<menu-item standard="quit">Quit Stopwatch</menu-item>
</status-item>
```

| Attribute | Value | Meaning |
|---|---|---|
| `key` | static text, default `main` | macOS keeps the place of the item under it. Two mounted items with one key stop the app |
| `icon` | `Mac.Icon` | An SF Symbol |
| `title` | `Str` | The text beside the icon, on one line, with monospaced digits |
| `aria-label` | `Str` | The accessible name and the tooltip |

With `<menu-item>`, `<menu>` or `<divider>` children, a click opens the menu, and the items show no keys. With no children, a click sends `onclick`. To show a window from the menu, set its `visible` and call `ctx.focus!("#id")`.

## Dock badge and progress

A `<dock-tile>` changes the Dock icon while it is mounted. It has no view and no children.

<!-- with macos
Model : { open_tasks : U64, done : U64, total : U64 }
-->

```boink
<dock-tile badge={if open_tasks == 0 "" else open_tasks.to_str()} progress={Determinate({ completed: done, total: total })} />
```

| Attribute | Value | Meaning |
|---|---|---|
| `badge` | `Str` | The red badge. Empty: no badge |
| `progress` | `Mac.DockProgress`: `Idle`, `Indeterminate`, `Determinate({ completed, total })` | A bar on the icon. A `total` of 0 counts as 1, and `completed` stops at `total` |

With several mounted, the one mounted last counts.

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
| The main window without `onclose` closes | The app ends, also with hidden windows. With a status item and no other window, the app keeps running |

## No Dock icon

`MacBundle.dock_icon(Bool.False)` makes an app with no Dock icon, no App Switcher entry and no menu bar. The app keeps running without a window. Only a bundle has this: `boink run` and `boink dev` show the Dock icon.

## Specs

The steps `status-item`, `reopen` and `expect-running` are host steps: write them in `(only macos ...)`.

| Step | Meaning |
|---|---|
| `close-window` | A close of the main window. With `onclose`, the app gets it |
| `reopen` | A click on the Dock icon |
| `status-item "KEY" "ITEM"` | A choice in the menu of the status item with that key. With the key only, a click on an item that has no menu |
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
