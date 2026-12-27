---
description: "Replace the launch screen and the icon of a Boink Android or iOS app, and add your own images."
---

A new app has the Boink logo on a white launch screen, and the Boink logo as its icon. To use your own, replace resources in the host project of the platform.

The host project is in the unpacked platform bundle in the cache of Roc. The platform URL in `app.roc` contains the hash of the bundle. `boink` and the packaging scripts have no option for these files, so keep your own copies. Another version of the platform is in another directory, which has the Boink files again.

## Android

The files are under `<platform>/android/host/app/src/main/res/`.

| Resource | What it is |
|---|---|
| `drawable/splash_icon` | The image of the launch screen |
| `color/boink_splash_background` | The color behind it |
| `mipmap/ic_launcher_foreground` | The image of the app icon |
| `color/ic_launcher_background` | The color behind the icon |

Keep the names. Android 12 and later shows the launch screen as the system splash screen. On Android 10 and 11, the launch screen is a window background.

## iOS

The files are in `<platform>/ios/app/Assets.xcassets`. Replace the images of these sets:

| Set | What it is |
|---|---|
| `AppIcon` | The app icon |
| `LaunchLogo` | The image of the launch screen |
| `LaunchBackground` | Its background color |

`ios.sh link` compiles the catalog into your app.

## The name of the app

The name under the icon and the application id are options of the packaging step. See [Ship to a store](/docs/mobile/store).

## Images for your pages

`<image asset="logo" />` and a tab `icon` find an image by name: on Android a drawable in the `res` directory of the host project, on iOS an image set of `Assets.xcassets`. For most images, a remote `src` is simpler. See [Phone elements](/docs/mobile/elements#images).
