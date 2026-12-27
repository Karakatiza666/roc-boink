---
description: "Make an Android or iOS app with native elements and the same model and handlers, and learn what to install on which computer."
---

A Boink phone app draws the phone's own controls: Jetpack Compose on Android, SwiftUI and UIKit on iOS. There is no web view. The model, the handlers and the template blocks are those of every Boink app. The elements are different because a phone has no HTML.

## What you need

You need `boink` and `roc`, so [install them first](/docs/boink/getting-started#install). Then install the tools of the phone system:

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

For iOS, use `--platform=ios` and `--host=ios`. The counter looks like this on both:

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

## One template, two systems

The same `Counter.boink` builds for Android and iOS. Only the platform line of `app.roc` differs. A few things work on one system only, and the pages of this group state which.

`boink check app.roc` and `boink test app.roc` need no phone.

## Next steps

- [Run in dev mode](/docs/mobile/dev-mode), on an [Android device](/docs/mobile/android-device) or the [iOS simulator](/docs/mobile/ios-simulator).
- [Phone elements](/docs/mobile/elements) and [Controls](/docs/mobile/controls).
- [Native stack and Back](/docs/mobile/stack), for more than one screen.
