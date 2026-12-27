---
description: "Run a Boink app in the iOS simulator on a Mac with Xcode, and learn what the simulator does not show."
---

iOS apps need a Mac with Apple silicon and Xcode 26 or newer. The simulator needs no Apple account.

## Boot a simulator

boink uses a booted simulator. It does not boot one for you.

```sh
xcrun simctl list devices available
xcrun simctl boot "NAME"
open -a Simulator
boink dev --host=ios app.roc
```

With more than one booted simulator, give `--device=NAME` or its UDID. On a system other than macOS, `boink dev --host=ios` stops with a message.

## Without boink dev

```sh
boink build --target=arm64mac --output=app.a app.roc
sh <platform>/ios/ios.sh link sim app.a Notes.app
xcrun simctl install booted Notes.app
```

`<platform>` is the directory of the unpacked `roc-boink-ios` bundle in the cache of Roc. `ios.sh link` signs the simulator app ad hoc. `arm64mac` is the right target because `ios.sh` marks the archive for iOS.

## What is not tested on a real iPhone

iOS support is tested in the simulator only. It was not tried on a real iPhone or iPad. The things that were not tried include:

- gestures with a real finger, such as a fast swipe back or a drag of a sheet
- the VoiceOver escape gesture, iPad layout, rotation, and going to the background during a transition
- the frame rate of animations on a device

The lowest version that the app accepts is iOS 17, and no test runs on iOS 17 itself. Test on your own devices before you publish.

## What differs from Android

| On iOS | On Android |
|---|---|
| `lazy` after the key of an `{#each}` is the compile error `LAZY TARGET` | A [lazy each](/docs/boink/each#lazy-lists) in a `<list>` works |
| `<gpu-surface>` is an empty view | A surface for GPU kernels |
| `<image ios-symbol="name">` shows an SF Symbol | Not available |
| No system Back button or key | [Back](/docs/mobile/stack#back) |

To run on your own iPhone, sign a device build. See [Ship to a store](/docs/mobile/store).
