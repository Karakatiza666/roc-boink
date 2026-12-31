# 1. Your first window

Boink also draws your page in a native window, with [Blitz](https://github.com/DioxusLabs/blitz), an HTML and CSS renderer with no browser inside.

> [!NOTE]
> Blitz shares its pages with the web: the same `.boink` files, HTML and CSS. The [Basics](../../basics/01-hello) and the [Web lessons](../../web/01-fetch) teach what the two share, so do the Basics first. The Blitz lessons cover what a native window adds, and what does not carry over from the web.

This is the counter from the Basics, as a desktop app:

```html
<main>
	<boink:title>Counter: {count}</boink:title>
	<h1>Hello, desktop</h1>
	<p>You clicked {count} times.</p>
	<button onclick={|_| count = count + 1}>Click me</button>
</main>
```

The element `<boink:title>` sets the title of the window, and the title follows the model. The one difference from a web app is the platform line of `app.roc`:

```roc
pf: platform "../../../platforms/blitz/main.roc",
```

In a checkout of this repository, start the lesson:

```sh
cd tutorial/blitz/01-first-window
boink dev app.roc
```

The first start builds the Blitz host, which is the native part of the platform. That needs Rust (`cargo`) and takes a few minutes.

Without a checkout, make a new project instead:

```sh
boink new my-window --platform=blitz
cd my-window
```

Copy the `Page.boink` of this lesson into `my-window/src`. In `src/app.roc`, change `import /lib/components/Counter` to `import Page`, and each `Counter.` to `Page.`. Then run `boink dev`.

A window opens. Blitz draws it on the GPU. On Linux you need a Vulkan driver, and [No usable GPU](../../../site/content/blitz/no-gpu.md) helps when the window does not open.

## Try it

- Change the heading in `Page.boink` and save. The window shows the new heading.
- Click a few times, then edit the text. The count stays.

Next: [2. The same view](../02-same-view)
