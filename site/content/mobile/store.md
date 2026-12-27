---
description: "Package a Boink app for Google Play or for an iPhone: application id, version, signing keys and what each store needs."
---

An app has its own identity: an application id, a name and a version. You give them when you package the app. Two apps with different ids install side by side.

## Android

On Linux, build one archive for each processor type, and then package them:

```sh
boink build --target=arm64glibc --output=app-arm64.a app.roc
boink build --target=x64glibc --output=app-x64.a app.roc

export APP_ID=com.example.notes APP_NAME="Field Notes" VERSION_CODE=1 VERSION_NAME=1.0
export KEYSTORE=$HOME/keys/upload.jks KEY_ALIAS=upload
read -rs KEYSTORE_PASSWORD && export KEYSTORE_PASSWORD

sh <platform>/android/apk.sh bundle  out arm64-v8a=app-arm64.a x86_64=app-x64.a
sh <platform>/android/apk.sh release out arm64-v8a=app-arm64.a x86_64=app-x64.a
```

`bundle` writes `out/app-release.aab` for Google Play. `release` writes `out/app-release.apk` to install by hand. `<platform>` is the directory of the `roc-boink-android` bundle in the cache of Roc.

| Variable | Value |
|---|---|
| `APP_ID` | Such as `com.example.notes`. A store never lets you change it |
| `APP_NAME` | The name under the icon |
| `VERSION_CODE` | A whole number from 1. Each upload to Google Play needs a larger one |
| `VERSION_NAME` | The version that people see, such as `1.2.0` |
| `KEYSTORE`, `KEY_ALIAS`, `KEYSTORE_PASSWORD` | Your signing key. `KEY_PASSWORD` defaults to `KEYSTORE_PASSWORD` |

`bundle` and `release` need the first four. Without `KEYSTORE` the files are not signed.

Make a key once:

```sh
keytool -genkeypair -keystore upload.jks -alias upload -keyalg RSA -keysize 2048 -validity 10000
```

> [!NOTE]
> Keep the key file and its password safe and out of the repository. An update of your app must be signed with the same key.

## iOS

On a Mac, build the archive and then link it:

```sh
boink build --target=arm64mac --output=app.a app.roc
sh <platform>/ios/ios.sh link device app.a Notes.app --bundle-id com.example.notes --name "Field Notes" --version 1.0 --build 1 --sign "Apple Distribution: ..."
```

| Option | Value | Default |
|---|---|---|
| `--bundle-id` | The bundle identifier | `dev.boink.app` |
| `--name` | The name under the icon | The name of the `.app` |
| `--version` | One to three numbers with dots | `1.0` |
| `--build` | Grows with each upload | `1` |
| `--scheme` | For [links into the app](/docs/mobile/links) | none |
| `--sign` | A signing identity of your developer account | not signed |

To run on your own iPhone you need an Apple ID, a signing certificate from Xcode and a provisioning profile for the device and the bundle id. `ios.sh` does not add a profile. To publish, you need the paid Apple Developer Program.

`ios.sh` makes a `.app`. It does not upload to App Store Connect. A device build of Boink has not been tried on a real iPhone, and publishing through Apple has not been tried.

See also [Launch screen and icon](/docs/mobile/icon).
