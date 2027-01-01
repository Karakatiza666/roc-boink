---
description: "Build an Android or iOS app with native controls, using the same model and event handlers as any Boink app, and see what to install on which computer."
---

A Boink phone app renders the native controls of the phone: Jetpack Compose on Android, SwiftUI and UIKit on iOS. There is no web view. The model, the event handlers and the template blocks are the same as in every Boink app, while the elements differ, because a phone has no HTML.

## Install

You need two programs: `boink`, which compiles templates and runs the development tools, and `roc`, the Roc compiler. On your Linux computer or your Mac, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.10 --roc pinned
```

Write `/boink` after the repository name, otherwise the tool is installed as `roc-boink`. The `--roc pinned` flag builds boink with the Roc version that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-31`, and put it on your `PATH`, or pass its location to a command with `--roc=<path>`. `boink new` uses `curl` to download the list of release files.

## What you need

Then install the toolchain of the target system:

| You make | Computer | Also install | Runs on |
|---|---|---|---|
| An Android app | Linux on x86_64 | The Android SDK (`ANDROID_HOME`), NDK 27.2.12479018, JDK 21, Gradle | Android 10 or newer |
| An iOS app | A Mac with Apple silicon | Xcode 26 or newer | iOS 17 or newer |

> [!NOTE]
> The script that produces an APK (`apk.sh`) uses the toolchain of the NDK that you install, so it also finds the macOS and Windows ones. On Windows it needs a POSIX shell, such as Git Bash. Only Linux has been tried.

The iOS libraries are built for arm64 only.

## Make an app

```sh
boink new my-app --platform=android
cd my-app
boink dev --host=android
```

For iOS, use `--platform=ios` and `--host=ios`. The app starts on the phone or the simulator with a counter. The project has these files, and directories in `src/` for your routes and code, each with only a `.gitkeep` so that git keeps it:

| File | What it is |
|---|---|
| `src/lib/components/Counter.boink` | The model and the view. This is where you work |
| `src/app.roc` | Names the platform and the packages, and wires the view to them |
| `.gitignore` | Excludes `.boink/`, where boink keeps its generated files |

The counter looks the same on both systems:

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<column spacing={12} padding={All(20)} align={Center}>
	<text text-style={DisplayLarge}>{count}</text>
	<row spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button onclick={|_| count = 0}>Reset</button>
		<button variant={Filled} onclick={|_| count = count + 1}>+</button>
	</row>
</column>
```

A `<column>` stacks its children vertically, and a `<row>` lays them out side by side. All text goes in `<text>` or `<button>`, and an HTML element such as `<div>` is a compile error.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Add `<text>Clicks so far</text>` before the first `<text>`, and save. The app changes immediately, because a markup change needs no build.
2. Change `count + 1` to `count + 10`, and save. This is a code change, so boink rebuilds and restarts the app, and your count is preserved.

When you make a mistake, a banner in the app reports the error at its line in the `.boink` file. See [Dev mode](/docs/mobile/dev-mode).

## One template, two systems

The same `Counter.boink` builds for both Android and iOS, and only the platform in the header of `app.roc` differs. A few features work on one system only, and the pages about phones say which.

`boink check` reports type errors, and `boink test` runs the `expect`s in your modules. For an Android app, it then runs the specs of `src/specs/` on the Linux test host of the platform. iOS has no spec host yet, so use `boink test --no-specs` there. Neither command needs a phone.

## Next steps

- Run the app on an [Android device](/docs/mobile/android-device) or in the [iOS simulator](/docs/mobile/ios-simulator).
- [Phone elements](/docs/mobile/elements) and [Controls](/docs/mobile/controls).
- [Native stack and Back](/docs/mobile/stack), for more than one screen.
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
