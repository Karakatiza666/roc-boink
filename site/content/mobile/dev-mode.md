---
description: "Run a phone app with boink dev on an Android phone, an emulator or the iOS simulator: what updates on each save and what is preserved."
---

`boink dev` builds your app, starts it on a phone or a simulator, and pushes every change to it.

```sh
boink dev --host=android app.roc    # an Android phone or emulator
boink dev --host=ios app.roc        # the iOS simulator, on a Mac
```

boink installs a development app with the id `dev.boink.host`, which does not replace your own installed app.

For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows errors as you type.

## What happens on a save

| You do | What happens |
|---|---|
| Change the markup | The app shows the new markup. No build runs |
| Change the text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Change the code | boink rebuilds and restarts the app with its model restored |
| Make a compile error | A banner at the bottom of the screen shows the report, while the app keeps running its last good build |
| Fix the error | The next successful build removes the banner |
| Press Ctrl-C | The app stops and saves its model |

## How the model is kept

After a code change, boink restores the model that the app had: it serializes the model to JSON before the rebuild and parses it back afterwards. If the new build cannot parse it, for example because a field was renamed, the app starts with the model that `init!` returns.

To serialize the model your own way, define `keep` in `app.roc` and pass it to `main`. This is the default behavior without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model that `init!` returns, so you can restore only a part of the old model. A model that contains a type with no JSON representation needs its own `keep`, and boink names that type. Release builds ignore `keep`.

## Choose a device

With one device connected, boink uses it. With several, name one:

```sh
boink dev --host=android --device=emulator-5554 app.roc
```

For Android, `--device` takes the serial that `adb devices` shows, or you can set `ANDROID_SERIAL`. For iOS, it takes the UDID or the name of a booted simulator.

## Android and iOS

| | Android | iOS |
|---|---|---|
| Real phone | Yes, with USB debugging | No. Only the simulator |
| Emulator or simulator | Start it yourself | Boot it yourself |

For details, see [Android device](/docs/mobile/android-device) and [iOS simulator](/docs/mobile/ios-simulator). To run on a real iPhone, build and sign the app. See [Ship to a store](/docs/mobile/store).
