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
| `Contents/Info.plist` | The name, the identifier, the versions, the minimum system and the data of [Build.roc](#bundle-data-in-buildroc) |
| `Contents/Resources/assets/` | A copy of the app's `assets/`, such as images for `<asset-image>` |
| `Contents/Resources/AppIcon.icns` | The icon, from `assets/icon.png` or `--icon` |
| `Contents/Frameworks/` | The GPU libraries, only for an app that uses the GPU |

A program finds its assets in `Contents/Resources/assets`, else in `assets/` beside it. The variable `ROC_ASSETS` names another directory.

## Options

| Option | Sets | Without it and [Build.roc](#bundle-data-in-buildroc) |
|---|---|---|
| `--name=NAME` | The name of the `.app` and in the menu bar | The name of the app file, or of its directory for `app.roc`. For `src/app.roc`, the directory above `src/` |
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
		.microphone_usage("Notes records voice memos.")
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
| `microphone_usage` | `NSMicrophoneUsageDescription` | Why the app records. macOS shows it when it asks the user. Not empty. See [Usage texts](#usage-texts) |
| `camera_usage` | `NSCameraUsageDescription` | The same for the camera |
| `document_types` | `CFBundleDocumentTypes` | At most 16. A type is a UTI, or `audio`, `image`, `video`. An extension is 1 to 31 of `a-z`, `0-9`, `_`, `-` |
| `plain_http` | `NSAppTransportSecurity` | At most 64 hosts, with no scheme and no port |
| `dock_icon(Bool.False)` | `LSUIElement` | No Dock icon and no menu bar |
| `sandbox` | `BoinkSandbox` | See [App Sandbox](#app-sandbox) |

A value that breaks a rule is the error `MACOS BUNDLE` at its line of `Build.roc`, and no `.app` is made. A document type only declares the type: the app does not yet open a file that Finder gives it. With `--no-plugins` the `Build.roc` is not read.

Give your app its own `--id` before you give it to anybody. macOS keeps the app's storage under this name.

A second run replaces `Notes.app`. If you made a `Notes.app` yourself, the command fails and leaves it as it is.

## Usage texts

macOS refuses to capture from the microphone or the camera when `Info.plist` has no usage text for it. Then [`Media.open!`](/docs/boink/media) answers `NotHere` with the name of the key.

| App | `boink bundle` |
|---|---|
| With `Grant.microphone` or `Grant.camera` and no text for it | Fails and names the call |
| Without `grants`, uses `Media`, and has no text | Warns. It cannot tell what the app captures |

Notifications and the other services of boink need no usage text.

With `--sign` the capture also needs an entitlement in the signature. See [Entitlements of the hardened runtime](#entitlements-of-the-hardened-runtime).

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

### The grants of the app

For an app with [grants](/docs/boink/grants), `boink bundle` compares `sandbox` with the grants and the services of the program. An entitlement that a grant needs and `sandbox` does not list is an error. An entitlement that no grant needs gives a warning. An app without `grants` is checked for one thing only: if it uses `Media` and has a [usage text](#usage-texts), `sandbox` must list the device of that text.

| Grant or call | Entitlement |
|---|---|
| `Grant.http`, `Grant.tcp` | `Network` |
| `Grant.files` | `PickedFiles` or `PickedFilesReadOnly`. An app that saves files must list `PickedFiles`: the check does not see that the app writes |
| `Files.remember!` | `RememberedFiles` |
| `Grant.print` | `Printing` |
| `Grant.camera` | `Camera` |
| `Grant.microphone` | `Microphone` |
| `Grant.processes` | None. A sandboxed app cannot start programs, so `sandbox` with this grant is an error |

The other grants need no entitlement.

## Signature and notarization

An ad-hoc signature is good for your own Mac. To give the app to others, you need a Developer ID Application certificate, and Apple must notarize the app. With `--sign` the command signs for that, with the hardened runtime and a timestamp. With `--notarize` it also has the app notarized:

```sh
boink bundle --name=Notes --id=com.example.notes --sign="Developer ID Application: Your Name (TEAMID)" --notarize
```

| Step | Command |
|---|---|
| 1. Zip the signed app | `ditto -c -k --keepParent` |
| 2. Send it to Apple and wait | `xcrun notarytool submit --wait` |
| 3. Attach the ticket to the app, and check it | `xcrun stapler staple`, `xcrun stapler validate` |
| 4. Zip the app again: `Notes.zip`, the file to publish | `ditto -c -k --keepParent` |

If Apple does not accept the app, the command shows the submission id and fails. The signed `Notes.app` stays, and no `Notes.zip` is written. `xcrun notarytool log ID` says why.

The command reads the Apple credentials from the environment only, and does not print them. Set one of these:

| Variables | What they are |
|---|---|
| `BOINK_NOTARY_PROFILE` | A keychain profile that you made with `xcrun notarytool store-credentials PROFILE` |
| `BOINK_NOTARY_KEY`, `BOINK_NOTARY_KEY_ID`, `BOINK_NOTARY_ISSUER` | An App Store Connect API key: the path of the `.p8` file, the key id and the issuer id |

`--notarize` without `--sign` or without credentials fails before the build. CI of boink runs it with stand-ins for Apple's tools only: nobody has notarized an app with it yet.

### Entitlements of the hardened runtime

The hardened runtime blocks the microphone and the camera unless the signature has their entitlement. With `--sign`, `boink bundle` adds it for each capture device of the app:

| App with [grants](/docs/boink/grants) | App without `grants` that uses `Media` | Entitlement |
|---|---|---|
| `Grant.microphone` | `microphone_usage` | `com.apple.security.device.audio-input` |
| `Grant.camera` | `camera_usage` | `com.apple.security.device.camera` |

| App | Entitlements of the signature |
|---|---|
| With `sandbox` | Those of [`sandbox`](#app-sandbox) |
| With a capture device and `--sign` | Those of the table above |
| Ad hoc, or with no capture device | None |

The other grants need none. A program that your app starts and that controls another app with Apple events needs `com.apple.security.automation.apple-events`, which `boink bundle` does not add.

### GitHub Actions

Add these secrets to the repository:

| Secret | What it is |
|---|---|
| `CERTIFICATE_P12` | The Developer ID Application certificate and its key, exported as `.p12` and then `base64` |
| `CERTIFICATE_PASSWORD` | The password of the `.p12` file |
| `SIGN_IDENTITY` | `Developer ID Application: Your Name (TEAMID)` |
| `NOTARY_KEY_P8` | The text of the `.p8` file of the API key |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER` | The key id and the issuer id |

```yaml
jobs:
  release:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
      # Install roc and boink here.
      - name: Import the certificate
        env:
          CERTIFICATE_P12: ${{ secrets.CERTIFICATE_P12 }}
          CERTIFICATE_PASSWORD: ${{ secrets.CERTIFICATE_PASSWORD }}
        run: |
          echo "$CERTIFICATE_P12" | base64 --decode > "$RUNNER_TEMP/certificate.p12"
          security create-keychain -p "$CERTIFICATE_PASSWORD" build.keychain
          security unlock-keychain -p "$CERTIFICATE_PASSWORD" build.keychain
          security set-keychain-settings -lut 21600 build.keychain
          security import "$RUNNER_TEMP/certificate.p12" -k build.keychain -P "$CERTIFICATE_PASSWORD" -T /usr/bin/codesign
          security set-key-partition-list -S apple-tool:,apple: -s -k "$CERTIFICATE_PASSWORD" build.keychain
          security list-keychains -d user -s build.keychain
      - name: Bundle and notarize
        env:
          SIGN_IDENTITY: ${{ secrets.SIGN_IDENTITY }}
          NOTARY_KEY_P8: ${{ secrets.NOTARY_KEY_P8 }}
          BOINK_NOTARY_KEY_ID: ${{ secrets.NOTARY_KEY_ID }}
          BOINK_NOTARY_ISSUER: ${{ secrets.NOTARY_ISSUER }}
        run: |
          echo "$NOTARY_KEY_P8" > "$RUNNER_TEMP/notary.p8"
          BOINK_NOTARY_KEY="$RUNNER_TEMP/notary.p8" boink bundle --name=Notes --sign="$SIGN_IDENTITY" --notarize app.roc
      - uses: actions/upload-artifact@v4
        with:
          name: Notes
          path: Notes.zip
```

## GPU apps

For an app that calls [`GpuDevice.open!`](/docs/boink/gpu), the command puts `libboink_gpu.dylib` and `libwgpu_native.dylib` in `Contents/Frameworks`, signs them. The licenses of the code in the app are in `Contents/Resources/licenses`.

To practice this in a small app, do the lesson [A release build](/tutorial/macos/app-bundle).
