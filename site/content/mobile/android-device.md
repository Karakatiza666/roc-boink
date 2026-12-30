---
description: "Run a Boink app on an Android phone or emulator, build a debug APK, and reach a server on your computer."
---

You can run your app on a real phone or an emulator. You need the [Android tools](/docs/mobile/getting-started#what-you-need) on a Linux computer, and a phone with Android 10 or newer and an arm64 or x86_64 processor.

## Connect

For a phone, turn on USB debugging in its developer options, connect it, and accept the prompt on the phone. For an emulator, start one:

```sh
emulator -avd NAME
adb devices
boink dev --host=android app.roc
```

boink looks for `adb` in `ANDROID_HOME/platform-tools`, and then on your `PATH`.

| `adb devices` shows | What boink does |
|---|---|
| One device | Uses it |
| Several | Asks for `--device=SERIAL` |
| A device that is offline or unauthorized | Shows its state and stops |
| Nothing | Asks you to start an emulator or connect a phone |

## A debug APK

To install the app without `boink dev`, build an APK: first build one archive per processor architecture, then link them:

```sh
boink build --target=arm64glibc --output=app-arm64.a app.roc
boink build --target=x64glibc --output=app-x64.a app.roc
sh <platform>/android/apk.sh apk out arm64-v8a=app-arm64.a x86_64=app-x64.a
adb install out/app-debug.apk
```

`<platform>` is the directory of the unpacked `roc-boink-android` bundle in the cache of Roc. Its hash is in the platform URL of `app.roc`.

## A server on your computer

A release APK allows HTTPS only, while a debug APK also allows plain `http://127.0.0.1` and `http://localhost`. Forward the port so that the phone can reach your computer:

```sh
adb reverse tcp:8000 tcp:8000
```

A request from a phone needs a full URL, because an app has no page URL to resolve `/api` against. See [HTTP](/docs/boink/http).

## What was not tested on a phone

Boink's automated checks of screens, sheets and animations run on an emulator. A real finger on a sheet or a gesture, what TalkBack announces after a rotation, and the frame rate on a real phone were not tested, so try your app on your own phone.

For a release, see [Ship to a store](/docs/mobile/store).
