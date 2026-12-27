---
description: "Make a .app folder from the program of a macOS app: Info.plist, icon, assets and signature."
---

`boink build` writes a program, not a `.app` folder. A bundle is a folder with a fixed layout, which you can make with the tools of macOS.

```sh
boink build --output=Notes app.roc
```

```sh
mkdir -p Notes.app/Contents/MacOS Notes.app/Contents/Resources
cp Notes Notes.app/Contents/MacOS/Notes
cp -R assets Notes.app/Contents/Resources/assets
```

| In the bundle | What it is |
|---|---|
| `Contents/MacOS/Notes` | The program |
| `Contents/Info.plist` | The name, the identifier and the minimum system |
| `Contents/Resources/assets/` | The files that the app shows, such as images for `<asset-image>` |
| `Contents/Resources/AppIcon.icns` | The icon |
| `Contents/Frameworks/` | The GPU libraries, only for an app that uses the GPU |

A program finds its assets in `Contents/Resources/assets`, else in `assets/` beside it. The variable `ROC_ASSETS` names another directory.

## Info.plist

Write this as `Notes.app/Contents/Info.plist`, with your names:

```sh
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>Notes</string>
	<key>CFBundleIdentifier</key><string>com.example.Notes</string>
	<key>CFBundleName</key><string>Notes</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>15.0</string>
	<key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
```

## Icon and signature

Make `AppIcon.icns` from a 1024 pixel PNG with `sips` and `iconutil`, then sign:

```sh
codesign --force --sign - Notes.app
```

`-` makes an ad-hoc signature, which is good for your own Mac. To give the app to others, you need a Developer ID and notarization from Apple. No Boink script does that. Nobody has tried a bundle of a Boink app with them, or opened one from Finder by hand.

## With the repository

For the examples of the repository, `scripts/macos.sh bundle APP` makes the bundle with the icon and checks the files. The script needs a Mac and `assets/icon.png` in the app.

## GPU apps

For an app that calls [`GpuDevice.open!`](/docs/boink/gpu), `boink build` puts `libboink_gpu.dylib`, `libwgpu_native.dylib` and `wgpu-native.md` beside the program. Copy the two libraries to `Contents/Frameworks` and sign each one, and ship the license file.

To practice this in a small app, do the lesson [A release build](/tutorial/macos/app-bundle).
