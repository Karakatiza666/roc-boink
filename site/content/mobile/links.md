---
description: "Open a screen of your Android or iOS app from a link with your own URL scheme, such as notes://posts/3."
---

Your app can open links of its own scheme, such as `notes://posts/3`. The part after `NAME://` is the URL of a [route](/docs/boink/routing): `notes://posts/3?x=1` opens `/posts/3?x=1`.

## Give the app a scheme

The scheme is set when the app is packaged. On Android:

```sh
URL_SCHEME=notes sh <platform>/android/apk.sh apk out arm64-v8a=app-arm64.a
adb install out/app-debug.apk
adb shell am start -a android.intent.action.VIEW -d notes://posts/3
```

On iOS:

```sh
sh <platform>/ios/ios.sh link sim app.a Notes.app --scheme notes
xcrun simctl install booted Notes.app
xcrun simctl openurl booted notes://posts/3
```

A scheme is a lower-case letter, then lower-case letters, digits, `+`, `-` or `.`, and not `http` or `https`. How to make the archives is in [Android device](/docs/mobile/android-device#a-debug-apk) and [iOS simulator](/docs/mobile/ios-simulator#without-boink-dev).

## What opens

The page opens on top of the pages of its parent directories in `routes/`, so Back goes up through the app. With `routes/Page.boink`, `routes/posts/Page.boink` and `routes/posts/[id=U64]/Page.boink`, `notes://posts/3` gives the screens `/`, `/posts` and `/posts/3`.

| The app | What happens |
|---|---|
| Not running | Starts with these screens |
| Running | The stack becomes these screens. Screens at the start with the same URL keep their state |
| A screen that would be removed has a `<boink:leave>` draft | The link waits, and that page shows its question |

With [tabs](/docs/mobile/tabs), the tab that owns the URL is selected.

## Links are not trusted

Anyone can send a link. One with a user, a port, a space, a control character or a backslash, or longer than 2 KB, is dropped. An unknown URL shows your not-found page, and a page guard applies as for any move.

To open a web page or a mail link from your app, use `Router.load!(ctx, url)`. It opens `http`, `https` and `mailto` with the system.

The links that open your app are links with your own scheme. They are not links of a web domain (universal links or App Links).
