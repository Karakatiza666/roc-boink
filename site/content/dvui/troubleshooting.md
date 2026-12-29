---
description: "Solve common DVUI problems: compiler errors, tasks that do not run, frozen windows and Linux desktop issues."
---

## Errors of the compiler

`boink check app.roc` shows the errors at the lines of the `.boink` file.

| Error | Cause and fix |
|---|---|
| `UNKNOWN ELEMENT`, `UNKNOWN ATTRIBUTE` | The name is not in the [DVUI list](/docs/dvui/templates). HTML names such as `div` or `a` do not exist |
| `UNKNOWN VALUE` | A fixed text that the attribute does not accept, for example a wrong `align` |
| `UNKNOWN DIRECTIVE` | `style:` does not exist on DVUI |
| `VALUE EVENT` | `onclick` on a checkbox, slider, text field or the like. Use `bind:` or `onchange` |
| `LAZY PLACE` | A [lazy list](/docs/dvui/lazy-lists) that is not in a `scroll` |

A type error on an attribute with braces means that the value has the wrong type, for example a number where `width` needs `Px(n)`.

## While the app runs

Start the app with `--boink-check` to get exact messages. The message `each keys: ... is at items 2 and 5` means that two items of a list have the same key. Use an id as the key.

| Problem | Cause |
|---|---|
| A task does not run | Its element is in a hidden `{#if}` or a removed item. In a test script, add `sim` or `real` |
| A task stops early | It was canceled. See [who owns a task](/docs/boink/tasks#owners-and-canceling) |
| `task failed [...]` on standard error | A task returned an error. Put errors for the user in the model |
| The window freezes | A long computation in a task or handler. Call `io.yield!()?` in the loop of a task, or use a [worker](/docs/boink/gpu) |

A program started from a launcher shows no standard error. On Linux the host also writes these error lines to `~/.local/state/<app>/log` (or under `$XDG_STATE_HOME`). After a fatal error it writes a `crash-<ms>.txt` file beside it. `--boink-trace=trace.json` records the tasks for [Perfetto](https://ui.perfetto.dev).

## Linux desktop

| Problem | Fix |
|---|---|
| The title bar looks different from other apps | On GNOME the app draws its own title bar. With `BOINK_DECOR=libdecor`, the app uses the title bar of the system |
| No title bar at all | Start with `BOINK_DECOR=app` |
| Wayland causes trouble | `BOINK_VIDEO=x11` runs the app through X11 |
| `no file chooser` | Install `xdg-desktop-portal` with a backend, or `zenity` |
| `Desktop.open!` or `notify!` fail on Linux | Install `xdg-utils` or `libnotify-bin` |
| `Desktop.notify!` fails on Windows | Windows has no notifications in this platform |

## GPU

An app that uses the GPU and finds no adapter writes one line and does not open. Linux needs a Vulkan driver.
