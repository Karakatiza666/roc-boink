---
description: "Build the release program of a DVUI app for Linux, Windows and macOS, build a tool without a window, and see what to ship."
---

A release of a DVUI app is one program file. Images and fonts that the app compiles in are inside it.

```sh
boink build --opt=speed --output=my-app app.roc
```

`boink new` writes an `app.roc` that names the release files of the platform, so the build needs no other tools. The platform has a host for four targets. Name one to build for another system:

| `--target=` | System | What the user needs |
|---|---|---|
| `x64glibc` | Linux x86_64 | glibc 2.31 or newer, X11 or Wayland |
| `arm64glibc` | Linux arm64 | The same. Screen readers do not work |
| `x64mingw` | Windows x64 | A console window opens beside the app |
| `arm64mac` | macOS, Apple silicon | macOS 15 or newer |

SDL3 and DVUI are inside the program. The program loads the X11 or Wayland libraries when it runs.

## A tool without a window

The same app can be a command-line program that reads standard input and uses tasks:

```sh
boink build --headless --output=my-tool app.roc
```

It has no window code. A program with a window can also run without one: `./my-app --boink-run`.

## What to ship

| File | When |
|---|---|
| The program | Always |
| The license files of the platform bundle (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses/`) | Always, because they cover DVUI, SDL3 and the other code in your program |
| The wgpu-native library and `wgpu-native.md`, which `boink build` puts beside the program | An app that uses the [GPU](/docs/boink/gpu) |

The repository has a script that makes a Linux tarball with a desktop file and an icon: `scripts/package-dvui.sh app <app.roc>`. The script needs a checkout of the repository.

## Frame latency

A view written in Roc can set how many frames wait for the display. Put the setting on the main window. It applies to all windows, and the host reads it one time at the start.

```roc
Dvui.window([Dvui.title("Scope"), Dvui.latency(Smooth)], [])
```

| Value | Frames queued | Effect |
|---|---|---|
| `Low` (default) | 1 | The least input lag |
| `Smooth` | 2 | Fewer dropped frames when the GPU is busy, about one refresh more input lag |

In a `.boink` template it is an attribute of `<window>`: `<window latency="smooth">`, or `latency={...}` with a value. The setting has an effect only in an app that draws with the GPU.

To practice this in a small app, do the lesson [A release build](/tutorial/dvui/release).
