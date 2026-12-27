---
description: "Make a desktop app with Boink on Blitz, which draws HTML and CSS in a native window: what to install, your first window and the differences from the web."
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

A window opens with a counter. Edit `Counter.boink` and save, and the window shows the change. See [Dev mode](/docs/blitz/dev-mode).

You write the view as you write a web page:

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

`<boink:title>` sets the title of the window. The first argument of `init!` contains the arguments of the command line, one on each line.

## What differs from the web

`app.roc` names the Blitz platform. The template stays the same, but the environment around the page differs:

| On the web | On Blitz |
|---|---|
| An address bar and history | None. A [routed app](/docs/boink/routing) works, and draws its own Back button |
| A link inside the app, `href="/about"`, opens a page | In a routed app it opens the page. With no routes it opens nothing, so keep the current place in the model |
| A link to another site | `http`, `https` and `mailto` open in the user's browser or mail program. Other schemes open nothing |
| [`<boink:port>`](/docs/boink/boink-port) connects to JavaScript | Only the router's port `boink.nav`. Another name is the compile error `SUBSCRIPTION` |
| A page has no access to files and programs | The app can [use them](/docs/blitz/system) |
| Images load from a URL | Images are [compiled into the app](/docs/blitz/html-css#images-and-fonts) |

## Next steps

- [The Blitz lessons](/tutorial/blitz/first-window) teach one idea at a time, from the first window to a release.
- [HTML and CSS in a window](/docs/blitz/html-css)
- [Form fields](/docs/blitz/form-fields), [Modal dialogs](/docs/blitz/dialogs) and [Keyboard](/docs/blitz/keyboard)
- [Release bundle](/docs/blitz/release), to give the app to other people
