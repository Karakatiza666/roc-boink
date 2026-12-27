# 12. A release build

`boink build` writes one program. macOS shows an app as an `.app` folder, which you make around the program by hand.

In the project from [lesson 1](../01-first-window), copy this lesson's `Page.boink` over `Counter.boink`. Copy `Info.plist` into the project too. Then build:

```sh
boink build --opt=size --output=Counter app.roc
```

`--opt=size` makes a small program. You can start it with `./Counter`.

An app bundle is a folder with a fixed layout. Make it, copy the two files and sign the result:

```sh
mkdir -p Counter.app/Contents/MacOS
cp Counter Counter.app/Contents/MacOS/Counter
cp Info.plist Counter.app/Contents/Info.plist
codesign --force --sign - Counter.app
open Counter.app
```

`Info.plist` describes the bundle. These are its main keys:

```
	<key>CFBundleExecutable</key><string>Counter</string>
	<key>CFBundleIdentifier</key><string>com.example.Counter</string>
```

`CFBundleExecutable` is the name of the program in `Contents/MacOS`. `CFBundleIdentifier` is the unique name of your app, so put your own domain in it.

`codesign --sign -` makes an ad-hoc signature, which is good for your own Mac. A Mac blocks a copy that arrives through a browser, mail or AirDrop. To give the app to others, you need a Developer ID and notarization from Apple.

[Build a .app bundle](../../../site/content/macos/bundle.md) covers the icon, the assets and the GPU libraries.

## Try it

- Change the text of `<boink:title>` in `Counter.boink` and build the bundle again.
- Change `CFBundleShortVersionString` in `Info.plist` to `1.1` and sign again.

Next: [Phone, 1. First app](../../phone/01-first-app)
