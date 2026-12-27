---
description: "Run a phone app with boink dev on an Android phone, an emulator or the iOS simulator: what updates on a save and what stays."
---

`boink dev` builds your app, starts it on a phone or a simulator, and sends each change to it.

```sh
boink dev --host=android app.roc    # an Android phone or emulator
boink dev --host=ios app.roc        # the iOS simulator, on a Mac
```

boink installs a development app, which has the id `dev.boink.host`. It does not replace your own installed app.

## What happens on a save

| You do | What happens |
|---|---|
| Change the markup | The app shows the new markup. No build runs |
| Change the code | boink builds the app and restarts it. The model is kept |
| Make a compile error | A banner at the bottom of the screen shows the report. The app continues to run with its last good build |
| Fix the error | The next good build removes the banner |
| Press Ctrl-C | The app stops and saves its model |

## Choose a device

With one device, boink uses it. With several, name one:

```sh
boink dev --host=android --device=emulator-5554 app.roc
```

For Android, `--device` takes the serial that `adb devices` shows, or you can set `ANDROID_SERIAL`. For iOS, it takes the UDID or the name of a booted simulator.

## Android and iOS

| | Android | iOS |
|---|---|---|
| Real phone | Yes, with USB debugging | No. Only the simulator |
| Emulator or simulator | Start it yourself | Boot it yourself |

The details are in [Android device](/docs/mobile/android-device) and [iOS simulator](/docs/mobile/ios-simulator). To run on a real iPhone, build and sign the app. See [Ship to a store](/docs/mobile/store).
