---
description: "Run a phone app with boink dev on an Android phone, an emulator or the iOS simulator: what updates on a save and what stays."
---

`boink dev` builds your app, starts it on a phone or a simulator, and sends each change to it.

```sh
boink dev --host=android app.roc    # an Android phone or emulator
boink dev --host=ios app.roc        # the iOS simulator, on a Mac
```

boink installs a development app, which has the id `dev.boink.host`. It does not replace your own installed app.

For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.

## What happens on a save

| You do | What happens |
|---|---|
| Change the markup | The app shows the new markup. No build runs |
| Change the text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Change the code | boink builds the app and restarts it with its model |
| Make a compile error | A banner at the bottom of the screen shows the report. The app continues to run with its last good build |
| Fix the error | The next good build removes the banner |
| Press Ctrl-C | The app stops and saves its model |

## How the model is kept

After a code change the app gets the model that it had. boink saves the model as JSON text and reads it back after the build. When the new build cannot read the text, for example because a field has another name, the app starts with the model of `init!`.

To save or read the model in your own way, write `keep` in `app.roc` and give it to `main`. This is what boink does without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model of `init!`. With it you can keep only a part of the old model. A model with a type that has no JSON form needs its own `keep`, and boink names that type. A release build ignores `keep`.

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
