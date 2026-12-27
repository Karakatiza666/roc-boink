---
description: "Make a desktop app with Boink on Blitz: HTML and CSS drawn in a native window. What to install, the first window and what differs from the web."
---

On Blitz your app is a native program with its own window. You write the same `.boink` templates, HTML elements and CSS as for the web. [Blitz](https://github.com/DioxusLabs/blitz) draws them. There is no browser and no WebAssembly.

## What you need

| System | Released platform | A window also needs |
|---|---|---|
| Linux, x86_64 or AArch64, glibc 2.31 or newer | Yes | A Vulkan driver |
| Windows, x86_64 | Yes | A driver with Direct3D 12 or Vulkan |
| macOS | No. It builds only from a checkout of the repository | Metal |

You also need `boink` and `roc`: [install them first](/docs/boink/getting-started#install).

## Make an app

```sh
boink new my-window --platform=blitz
cd my-window
boink dev app.roc
```

A window opens with a counter. Edit `Counter.boink` and save: the window follows. See [Dev mode](/docs/blitz/dev-mode).

The view is a page as you know it from the web:

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<main>
	<boink:title>Counter: {count}</boink:title>
	<h1>Hello, desktop</h1>
	<p>You clicked {count} times.</p>
	<button onclick={|_| count = count + 1}>Click me</button>
	<style>
		main { font-family: sans-serif; margin: 16px; }
	</style>
</main>
```

`<boink:title>` sets the title of the window. The first argument of `init!` holds the arguments of the command line, one on each line.

## What differs from the web

`app.roc` names the Blitz platform. The template does not change. What changes is what is around the page:

| On the web | On Blitz |
|---|---|
| An address bar and history | None. A [routed app](/docs/boink/routing) works, and draws its own Back button |
| A link inside the app, `href="/about"`, opens a page | In a routed app it opens the page. With no routes it opens nothing: keep the place in the model |
| A link to another site | `http`, `https` and `mailto` open in the user's browser or mail program. Other schemes open nothing |
| [`<boink:port>`](/docs/boink/boink-port) talks to JavaScript | The compile error `SUBSCRIPTION` |
| Files and programs are closed to a page | The app can [use them](/docs/blitz/system) |
| Images load from a URL | Images are [compiled into the app](/docs/blitz/html-css#images-and-fonts) |

## Go on

- [HTML and CSS in a window](/docs/blitz/html-css)
- [Form fields](/docs/blitz/form-fields), [Modal dialogs](/docs/blitz/dialogs) and [Keyboard](/docs/blitz/keyboard)
- [Release bundle](/docs/blitz/release): give the app to other people.
