---
description: "Make an Android or iOS app with native elements and the same model and handlers, and learn what to install on which computer."
---

A Boink phone app draws the phone's own controls: Jetpack Compose on Android, SwiftUI and UIKit on iOS. There is no web view. The model, the handlers and the template blocks are those of every Boink app. The elements are different because a phone has no HTML.

## Install

You need two programs: `boink`, which compiles templates and runs the tools, and `roc`, the compiler of the language. On your Linux computer or your Mac, install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.9 --roc pinned
```

Write `/boink` after the name of the repository, because without it the tool gets the name `roc-boink`. `--roc pinned` builds boink with the version of Roc that the release was tested with.

Then get that version of [Roc](https://github.com/roc-lang/roc/releases), `nightly-2026-12-28`, and put it on your `PATH`. You can also give its path to a command with `--roc=<path>`. `boink new` downloads the list of the release files with `curl`.

## What you need

Then install the tools of the phone system:

| You make | Computer | Also install | Runs on |
|---|---|---|---|
| An Android app | Linux on x86_64 | The Android SDK (`ANDROID_HOME`), NDK 27.2.12479018, JDK 21, Gradle | Android 10 or newer |
| An iOS app | A Mac with Apple silicon | Xcode 26 or newer | iOS 17 or newer |

> [!NOTE]
> The step that makes an APK (`apk.sh`) uses the toolchain of the NDK that you install, so it also finds the macOS and Windows ones. On Windows it needs a POSIX shell, such as Git Bash. Only Linux has been tried.

The iOS libraries are for arm64 only.

## Make an app

```sh
boink new my-app --platform=android
cd my-app
boink dev --host=android app.roc
```

For iOS, use `--platform=ios` and `--host=ios`. The app starts on the phone or the simulator with a counter. The directory has two files:

| File | What it is |
|---|---|
| `Counter.boink` | The model and the view. You work here |
| `app.roc` | Names the platform and the packages, and connects the view to them |

boink keeps its generated files in `.boink/`. Leave that directory out of git. The counter looks like this on both systems:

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

`<column>` puts its children one below the other, `<row>` side by side. All text goes in `<text>` or `<button>`. An HTML element such as `<div>` is a compile error.

## Change something

Leave `boink dev` running. Press the plus button a few times, then edit `Counter.boink`:

1. Write `<text>Clicks so far</text>` before the first `<text>`, and save. The app changes at once, because markup needs no build.
2. Change `count + 1` to `count + 10`, and save. This is code, so boink builds the app and restarts it. Your number is still there.

When you make a mistake, a banner in the app shows the error with its line in the `.boink` file. See [Dev mode](/docs/mobile/dev-mode).

## One template, two systems

The same `Counter.boink` builds for Android and iOS. Only the platform line of `app.roc` differs. A few things work on one system only, and the pages on phones state which.

`boink check app.roc` finds type errors, and `boink test app.roc` runs the `expect` lines of your modules. They need no phone.

## Next steps

- Run the app on an [Android device](/docs/mobile/android-device) or in the [iOS simulator](/docs/mobile/ios-simulator).
- [Phone elements](/docs/mobile/elements) and [Controls](/docs/mobile/controls).
- [Native stack and Back](/docs/mobile/stack), for more than one screen.
- [`.boink` files](/docs/boink/boink-files) describes what a script contains, and [Editors](/docs/boink/editors) sets up VS Code or Zed.
