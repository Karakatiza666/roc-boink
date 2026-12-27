# 1. Your first window

A Boink app for macOS makes the windows and controls of AppKit from a template. It has no HTML, no CSS and no web view.

> [!NOTE]
> Do the [Basics](../../basics/01-hello) first. They teach the model, handlers, blocks and components, which are the same here. The elements differ: macOS has its own elements, such as `<vstack>` and `<text>`, and no HTML.

To run the app, you need a Mac with Apple silicon, macOS 15 or newer, `boink` and Roc. You do not need Xcode. `boink check` and `boink test` also work on other systems. [Getting started](../../../site/content/macos/getting-started.md) shows the setup.

Here is the counter:

```html
<vstack spacing={12} padding={All(20)} align={Center}>
	<boink:title>Counter</boink:title>
	<text text-style={LargeTitle} design={MonospacedDigits}>{count}</text>
	<hstack spacing={8}>
		<button onclick={|_| count = count - 1}>-</button>
		<button onclick={|_| count = 0}>Reset</button>
		<button role={Default} onclick={|_| count = count + 1}>+</button>
	</hstack>
</vstack>
```

A `<vstack>` puts its children one below the other, and an `<hstack>` puts them side by side. `<text>` shows text, and `<button>` is a push button. `role={Default}` makes "+" the default button, which the Return key presses. `<boink:title>` sets the title of the window. The app has one window, so there is no window element.

To run it, make a project, then copy the `Page.boink` of this lesson over its `Counter.boink`:

```sh
boink new my-app --platform=macos
cd my-app
boink dev app.roc
```

Run the other lessons the same way. In a checkout of this repository, you can run `boink dev app.roc` in the lesson directory. First build the macOS host with `scripts/macos.sh host`, which needs Xcode.

## Try it

- Rename `onclick` to `click` on one button and run `boink check app.roc`. Read the error.
- Change `count - 1` to `count - 10` and click "-".

Next: [2. Stacks](../02-layout)
