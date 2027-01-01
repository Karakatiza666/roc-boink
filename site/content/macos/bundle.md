---
description: "Make a .app folder of a macOS app with boink bundle: Info.plist, icon, assets and signature."
---

`boink build` writes a program. `boink bundle` builds the same program and puts it in a `.app` folder, which you can open from Finder. It runs on a Mac.

```sh
boink bundle --name=Notes --id=com.example.notes
```

```sh
open Notes.app
```

| In the bundle | What it is |
|---|---|
| `Contents/MacOS/Notes` | The program |
| `Contents/Info.plist` | The name, the identifier, the versions and the minimum system |
| `Contents/Resources/assets/` | A copy of the app's `assets/`, such as images for `<asset-image>` |
| `Contents/Resources/AppIcon.icns` | The icon, from `assets/icon.png` or `--icon` |
| `Contents/Frameworks/` | The GPU libraries, only for an app that uses the GPU |

A program finds its assets in `Contents/Resources/assets`, else in `assets/` beside it. The variable `ROC_ASSETS` names another directory.

## Options

| Option | Sets | Without it |
|---|---|---|
| `--name=NAME` | The name of the `.app` and in the menu bar | The name of the app file, or of its directory for `app.roc`. For `src/app.roc`, the directory above `src/` |
| `--id=ID` | The bundle identifier | `dev.boink.NAME` |
| `--icon=PNG` | The icon, a PNG of 1024 x 1024 pixels | `assets/icon.png`, else no icon |
| `--version=V`, `--build=N` | The version and the build number | `1.0` and `1` |
| `--url-scheme=S` | The scheme of the app's links | No scheme |
| `--sign=IDENTITY` | The identity of `codesign` | An ad-hoc signature |

The options of `boink build` work too, such as `--opt=size`. `--output` does not.

Give your app its own `--id` before you give it to anybody. macOS keeps the app's storage under this name.

A second run replaces `Notes.app`. If you made a `Notes.app` yourself, the command fails and leaves it as it is.

## Signature and notarization

An ad-hoc signature is good for your own Mac. To give the app to others, you need a Developer ID certificate, and Apple must notarize the app. With `--sign` the command signs for that, with the hardened runtime and a timestamp. You notarize the app yourself:

```sh
boink bundle --name=Notes --id=com.example.notes --sign="Developer ID Application: Your Name (TEAMID)"
ditto -c -k --keepParent Notes.app Notes.zip
xcrun notarytool submit Notes.zip --keychain-profile PROFILE --wait
xcrun stapler staple Notes.app
```

Store your Apple account once with `xcrun notarytool store-credentials PROFILE`. CI runs `boink bundle` on a Mac, but nobody has run these notarization steps yet.

## GPU apps

For an app that calls [`GpuDevice.open!`](/docs/boink/gpu), the command puts `libboink_gpu.dylib` and `libwgpu_native.dylib` in `Contents/Frameworks`, signs them. The licenses of the code in the app are in `Contents/Resources/licenses`.

To practice this in a small app, do the lesson [A release build](/tutorial/macos/app-bundle).
