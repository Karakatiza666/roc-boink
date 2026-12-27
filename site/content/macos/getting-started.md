---
description: "Make a native macOS app from .boink templates with AppKit windows and controls, and see what a Mac needs for the first run."
---

A Boink app for macOS uses the views and controls of AppKit. You write it as `.boink` templates, with the same [model and handlers](/docs/boink/model) as a web app. The elements are `vstack`, `hstack`, `text`, `button` and so on. They are not HTML elements. There is no web view.

## What you need

| You want to | You need |
|---|---|
| Build and run the app | A Mac with Apple silicon, macOS 15 or newer, `boink` and Roc |
| Only check the templates | `boink` and Roc on Linux or another system |

[Getting started](/docs/boink/getting-started#install) shows how to install `boink` and Roc. You do not need Xcode, because the platform has what the linker needs. `boink new` downloads the list of the release files with `curl`.

A macOS app is built only on a Mac. On another system, `boink check app.roc` still finds the errors.

## Make an app

```sh
boink new my-app --platform=macos
cd my-app
boink dev app.roc
```

A window opens with a counter. `app.roc` names the macOS platform, and `Counter.boink` contains the model and the view:

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<vstack spacing={12} padding={All(20)} align={Center}>
	<text text-style={LargeTitle} design={MonospacedDigits}>{count}</text>
	<hstack spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button onclick={|_| count = 0}>Reset</button>
		<button role={Default} onclick={|_| count = count + 1}>+</button>
	</hstack>
</vstack>
```

A `vstack` puts its children one below the other, and an `hstack` puts them side by side. `role={Default}` makes a button the default, which the Return key presses.

Edit the file while the app runs. See [Dev mode](/docs/macos/dev-mode).

## Check and build

```sh
boink check app.roc
boink test app.roc
boink build --output=my-app app.roc
```

`test` runs your `expect` lines. `build` writes the program. To make a `.app` folder from it, see [Build a .app bundle](/docs/macos/bundle).

## What is not checked

The macOS platform is tested by scripts on build machines. Nobody has checked the look of the menu bar, the focus rings, the live resize of a window or input with an input method by hand.

## Next steps

- [The macOS lessons](/tutorial/macos/first-window) teach one idea at a time, from the first window to a release.
- [Templates and AppKit elements](/docs/macos/templates)
- [Events and shortcuts](/docs/macos/events)
