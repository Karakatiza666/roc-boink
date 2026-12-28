# 12. A release build

`boink build` writes one program. macOS shows an app as an `.app` folder. `boink bundle` builds your app and writes that folder.

In the project from [lesson 1](../01-first-window), copy this lesson's `Page.boink` over `Counter.boink`. Then build the bundle and open it:

```sh
boink bundle --name=Counter --id=com.example.Counter --opt=size app.roc
open Counter.app
```

`--opt=size` makes a small program. `--id` is the unique name of your app, so put your own domain in it.

`Counter.app` is a folder. The program is in `Contents/MacOS`, and `Contents/Info.plist` holds the name, the identifier and the version.

The command signs the app ad hoc, which is good for your own Mac. A Mac blocks a copy that arrives through a browser, mail or AirDrop. To give the app to others, you need a Developer ID and notarization from Apple.

[Build a .app bundle](../../../site/content/macos/bundle.md) covers the icon, the assets, the signature and the GPU libraries.

## Try it

- Change the text of `<boink:title>` in `Counter.boink` and build the bundle again.
- Add `--version=1.1` to the command, then read `Counter.app/Contents/Info.plist`.

Next: [Phone, 1. First app](../../phone/01-first-app)
