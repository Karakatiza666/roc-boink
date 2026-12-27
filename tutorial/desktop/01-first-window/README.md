# 1. Your first window

Boink also draws your page in a native window, with [Blitz](https://github.com/DioxusLabs/blitz): an HTML and CSS renderer with no browser inside.

Here is the counter from the basics, as a desktop app:

```html
<main>
	<h1>Hello, desktop</h1>
	<p>You clicked {count} times.</p>
	<button onclick={|_| count = count + 1}>Click me</button>
</main>
```

The script is the same as on the web (see `Page.boink`). The only difference is one line of `app.roc`, the platform:

```roc
pf: platform "../../../platforms/blitz/main.roc",
```

To run it, start boink with the Blitz host:

```sh
cd tutorial/desktop/01-first-window
boink dev --host=blitz app.roc
```

In a checkout of this repository, the first start builds the Blitz host. That needs Rust (`cargo`) and takes a few minutes.

A window opens. Edit `Page.boink` and save: the window updates and keeps its model, as in the browser.

Blitz draws the window on the GPU. On Linux you need a Vulkan driver (`vulkaninfo --summary` lists one). If there is none, install `mesa-vulkan-drivers`, which can also draw on the CPU.

## Try it

- Change the heading and watch the window change.
- Click a few times, then edit the text. The count stays.

Next: [2. The same view](../02-same-view)
