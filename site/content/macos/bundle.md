---
description: "Make a .app folder of a macOS app with boink bundle: Info.plist, icon, assets and signature."
---

`boink build` writes a program. `boink bundle` builds the same program and puts it in a `.app` folder, which you can open from Finder. It runs on a Mac.

```sh
boink bundle --name=Notes --id=com.example.notes app.roc
```

```sh
open Notes.app
```

| In the bundle | What it is |
|---|---|
| `Contents/MacOS/Notes` | The program |
| `Contents/Info.plist` | The name, the identifier, the versions, the minimum system and the data of [Build.roc](#bundle-data-in-buildroc) |
| `Contents/Resources/assets/` | A copy of the app's `assets/`, such as images for `<asset-image>` |
| `Contents/Resources/AppIcon.icns` | The icon, from `assets/icon.png` or `--icon` |
| `Contents/Frameworks/` | The GPU libraries, only for an app that uses the GPU |

A program finds its assets in `Contents/Resources/assets`, else in `assets/` beside it. The variable `ROC_ASSETS` names another directory.

## Options

| Option | Sets | Without it and [Build.roc](#bundle-data-in-buildroc) |
|---|---|---|
| `--name=NAME` | The name of the `.app` and in the menu bar | The name of the app file, or of its directory for `app.roc` |
| `--id=ID` | The bundle identifier | `dev.boink.NAME` |
| `--icon=PNG` | The icon, a PNG of 1024 x 1024 pixels | `assets/icon.png`, else no icon |
| `--version=V`, `--build=N` | The version and the build number | `1.0` and `1` |
| `--url-scheme=S` | The scheme of the app's links | No scheme |
| `--sign=IDENTITY` | The identity of `codesign` | An ad-hoc signature |

The options of `boink build` work too, such as `--opt=size`. `--output` does not.

## Bundle data in Build.roc

The `macos` field of `Build` holds the data of the `.app`, so you do not give it on each command line. A flag of `boink bundle` wins over the value. The lists, `dock_icon` and `sandbox` have no flag. The other platforms ignore the field.

```roc Build.roc
app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.MacBundle

build : Build
build = Build.{
	macos: MacBundle.none
		.name("Notes")
		.id("com.example.notes")
		.version("1.2.0", "7")
		.copyright("(c) 2026 Jane Doe")
		.category("public.app-category.productivity")
		.language("en")
		.url_scheme("notes")
		.document_types([{ name: "Plain text", types: ["public.plain-text"], extensions: ["txt"], role: Editor, rank: Alternate }])
		.plain_http(["printer.local"])
		.dock_icon(Bool.True)
		.sandbox([Network, PickedFiles]),
}
```

| Call | `Info.plist` key | Rule |
|---|---|---|
| `name` | `CFBundleName`, `CFBundleDisplayName`, `CFBundleExecutable` | As `--name` |
| `id` | `CFBundleIdentifier` | A reverse DNS name |
| `version(version, build)` | `CFBundleShortVersionString`, `CFBundleVersion` | One to three numbers each |
| `copyright` | `NSHumanReadableCopyright` | No control characters |
| `category` | `LSApplicationCategoryType` | `public.app-category.` and a name |
| `minimum_macos` | `LSMinimumSystemVersion` | `15.0` or later |
| `language` | `CFBundleDevelopmentRegion` | A BCP 47 tag, `en` by default |
| `url_scheme` | `CFBundleURLTypes` | As `--url-scheme` |
| `document_types` | `CFBundleDocumentTypes` | At most 16. A type is a UTI, or `audio`, `image`, `video`. An extension is 1 to 31 of `a-z`, `0-9`, `_`, `-` |
| `plain_http` | `NSAppTransportSecurity` | At most 64 hosts, with no scheme and no port |
| `dock_icon(Bool.False)` | `LSUIElement` | No Dock icon and no menu bar |
| `sandbox` | `BoinkSandbox` | See [App Sandbox](#app-sandbox) |

A value that breaks a rule is the error `MACOS BUNDLE` at its line of `Build.roc`, and no `.app` is made. A document type only declares the type: the app does not yet open a file that Finder gives it. With `--no-plugins` the `Build.roc` is not read.

Give your app its own `--id` before you give it to anybody. macOS keeps the app's storage under this name.

A second run replaces `Notes.app`. If you made a `Notes.app` yourself, the command fails and leaves it as it is.

## App Sandbox

With `sandbox` in `Build.roc`, the app runs in the App Sandbox of macOS. It can do only what the list names. `sandbox([])` is the sandbox with nothing more. Storage, workers and the GPU need no name.

| Name | The app can | Entitlement |
|---|---|---|
| `Network` | Connect to servers, as HTTP does | `com.apple.security.network.client` |
| `Server` | Accept connections | `com.apple.security.network.server` |
| `PickedFiles` | Read and write the files that the user picks | `com.apple.security.files.user-selected.read-write` |
| `PickedFilesReadOnly` | Read the files that the user picks | `com.apple.security.files.user-selected.read-only` |
| `Downloads` | Read and write the Downloads folder | `com.apple.security.files.downloads.read-write` |
| `RememberedFiles` | Keep access to a picked file after it quits | `com.apple.security.files.bookmarks.app-scope` |
| `Printing` | Print | `com.apple.security.print` |
| `Camera` | Use the camera | `com.apple.security.device.camera` |
| `Microphone` | Use the microphone | `com.apple.security.device.audio-input` |

`boink bundle` signs the app with these entitlements, ad hoc or with `--sign`. If you sign the `.app` again with no entitlements, the app stops at its start and says so.

`boink run`, `boink build`, `boink dev` and `boink test` run the program outside the sandbox. Try a sandboxed app from its `.app`. A sandboxed app keeps its storage in its own container, so it does not see the storage of a run outside the sandbox.

## Signature and notarization

An ad-hoc signature is good for your own Mac. To give the app to others, you need a Developer ID certificate, and Apple must notarize the app. With `--sign` the command signs for that, with the hardened runtime and a timestamp. You notarize the app yourself:

```sh
boink bundle --name=Notes --id=com.example.notes --sign="Developer ID Application: Your Name (TEAMID)" app.roc
ditto -c -k --keepParent Notes.app Notes.zip
xcrun notarytool submit Notes.zip --keychain-profile PROFILE --wait
xcrun stapler staple Notes.app
```

Store your Apple account once with `xcrun notarytool store-credentials PROFILE`. CI runs `boink bundle` on a Mac, but nobody has run these notarization steps yet.

## GPU apps

For an app that calls [`GpuDevice.open!`](/docs/boink/gpu), the command puts `libboink_gpu.dylib` and `libwgpu_native.dylib` in `Contents/Frameworks`, signs them, and puts the license list `wgpu-native.md` in `Contents/Resources`.

To practice this in a small app, do the lesson [A release build](/tutorial/macos/app-bundle).
