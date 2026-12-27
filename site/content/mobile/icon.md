---
description: "Give a Boink Android or iOS app its own icon and launch screen, and add your own images."
---

A new app has the Boink logo on a white launch screen, and the Boink logo as its icon. To use your own, give the packaging step a PNG file for each.

## Android

Set the two variables when you run `apk.sh`:

```sh
APP_ICON=icon.png LAUNCH_IMAGE=launch.png sh <platform>/android/apk.sh apk out arm64-v8a=app-arm64.a
```

| Variable | The PNG file |
|---|---|
| `APP_ICON` | Square, at least 432 x 432 px. The system cuts its corners, to a circle on many phones |
| `LAUNCH_IMAGE` | Square. Keep the art in its middle two thirds (576 x 576 px), because Android 12 and later cuts it to a circle |

`<platform>` is the directory of the `roc-boink-android` bundle in the cache of Roc. The platform URL in `app.roc` contains the hash of the bundle. `boink dev` reads the two variables from the environment too.

## iOS

Give the two options to `ios.sh link`:

```sh
sh <platform>/ios/ios.sh link sim app.a Notes.app --icon icon.png --launch-image launch.png
```

| Option | The PNG file |
|---|---|
| `--icon` | 1024 x 1024 px, with no transparency |
| `--launch-image` | Square. Its size in points is a third of its size in pixels, so 384 x 384 px shows at 128 pt |

`boink dev` has no option for these, so the app that it runs on the simulator shows the Boink logo. The iOS options have not been run on a Mac.

## The background colors

The colors behind the icon and the launch image are white, and no option changes them. They are resources of the host project in the platform bundle: `color/ic_launcher_background` and `color/boink_splash_background` under `android/host/app/src/main/res/`, and `LaunchBackground` in `ios/app/Assets.xcassets`. A change there is lost when you use another version of the platform, so keep your own copy.

## The name of the app

The name under the icon and the application id are options of the packaging step. See [Ship to a store](/docs/mobile/store).

## Images for your pages

`<image asset="logo" />` and a tab `icon` find an image by name: on Android a drawable in the `res` directory of the host project, on iOS an image set of `Assets.xcassets`. For most images, a remote `src` is simpler. See [Phone elements](/docs/mobile/elements#images).
