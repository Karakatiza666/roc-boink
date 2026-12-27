# 1. First app

You can use the same model and handlers in a native phone app. A phone has no HTML, so the page uses the phone's own elements.

```html
<column spacing={12} padding={All(20)} align={Center}>
	<text text-style={DisplayLarge}>{count}</text>
	<row spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button variant={Filled} onclick={|_| count = count + 1}>+</button>
	</row>
</column>
```

`<column>` puts its children one below the other, and `<row>` puts them side by side. Put all text in `<text>` or a `<button>`. There is no `<div>` or `<p>`, and `boink check` reports an error if you write one.

Attributes with a value in braces take Roc values: `spacing` is the gap between children, `padding={All(20)}` is the space around them, and `text-style` and `variant` pick a ready-made look.

In `app.roc`, the platform is `android`, and the package `mobile` contains the extra features for phones.

## Run it

Your own project starts with `boink new my-app --platform=android`, or `--platform=ios`. In the lesson directory, or in that project:

```sh
boink dev --host=android app.roc
boink dev --host=ios app.roc
```

| Host | What it needs |
|---|---|
| `android` | The Android SDK (`ANDROID_HOME`), NDK 27.2.12479018, JDK 21 and Gradle. A running emulator, or a phone with USB debugging |
| `ios` | A Mac with Xcode 26 or newer, and a booted simulator |

`boink check app.roc` and `boink test app.roc` need no phone. The `expect` in `Page.boink` presses `+` and checks the text, as in the testing lesson of the basics.

The same `Page.boink` runs on iOS. In `app.roc`, change `platforms/android` to `platforms/ios` in the platform line. The later lessons work the same way.

The full rules are in [Run a phone app in dev mode](../../../docs/GUIDE.md#run-a-phone-app-in-dev-mode).

## Try it

- Add a Reset button with `variant={Outlined}` that sets `count = 0`.
- Change `DisplayLarge` to `HeadlineMedium`.

Next: [2. Controls](../02-controls)
