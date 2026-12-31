# 1. Your first window

A DVUI app is a desktop program that draws its window and widgets on the GPU. You write it as `.boink` templates, with the same model and handlers as a web app.

> [!NOTE]
> Do the [Basics](../../basics/01-hello) first. They teach the model, handlers, blocks and components, which are the same here. The elements differ: DVUI has its own elements, such as `<column>` and `<label>`, and no HTML.

This is a counter:

```html
<window title="Hello, DVUI" size="320 160">
	<column pad="16" gap="8">
		<label>You clicked {count} times.</label>
		<button onclick={|_| count = count + 1}>Click me</button>
	</column>
</window>
```

The root element is `<window>`. Its `title` and `size` belong to the desktop window. A `<column>` puts its children one below the other. `pad` is the space inside it, and `gap` is the space between its children. A `<label>` shows text, and a `<button>` runs its handler when the user clicks it.

The platform line of `app.roc` selects DVUI:

```roc
pf: platform "../../../platforms/dvui/main.roc",
```

## Run the lessons

You need `boink` and the Roc compiler (see [Install](../../../README.md#install)). Your system needs one of these:

| System | Needs |
|---|---|
| Linux (x86_64 or arm64) | glibc 2.31 or newer, and the X11 or Wayland libraries of a desktop system |
| Windows (x64) | Nothing more |
| macOS (Apple silicon) | macOS 15 or newer |

In a checkout of this repository on Linux, `boink dev app.roc` in a lesson directory builds the DVUI host first, which takes some minutes the first time. Another way, which works on every system, is one project for all DVUI lessons:

```sh
boink new my-app --platform=dvui
cd my-app
```

Copy this lesson's `Page.boink` into `my-app/src`, beside `app.roc`. In `my-app/src/app.roc`, change `import /lib/components/Counter` to `import Page`, and each `Counter.` to `Page.`. Then run:

```sh
boink dev
```

A window opens. See [Getting started](../../../site/content/dvui/getting-started.md) for what `boink dev` does when you save a file.

## Try it

- Change `title` to `"My counter"` and `size` to `"480 240"`.
- Add a second button, "Reset", with the handler `count = 0`.

Next: [2. Rows and columns](../02-layout)
