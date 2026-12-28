---
description: Boink is a UI framework for Roc. You write templates, and boink compiles them into exact updates of the view for the web, the desktop and the phone.
---
<script lang="roc" component>
import Demo
import LiveCounter
import PlatformLink

Binds : { demo : Demo.State }
</script>

Boink is a UI framework for [Roc](https://roc-lang.org). You write a view in a `.boink` file: HTML with Roc in the braces. A click changes your data, and Boink updates the page.

The same language makes web apps, desktop windows and phone apps.

## A component

This is a whole component, `Counter.boink`. The script declares the data of the page and its start value. The markup shows the data.

```boink Counter.boink
<script lang="roc">
Model : { count : I64 }

init! = |_args, _ctx| { count: 0 }
</script>

<div>
	<button onclick={|_| count = count - 1}>-</button>
	<b>{count}</b>
	<button onclick={|_| count = count + 1}>+</button>
	{#if count > 9}<p>That is a lot.</p>{/if}
</div>
```

<LiveCounter bind:demo={demo} />

`count` is a field of the model. The handler `|_| count = count + 1` writes the field, and Boink puts the new number into the `<b>`. When `count` passes 9, the `<p>` appears. Boink changes nothing else on the page.

There are no messages to define and no update function to write.

## How it works

The compiler, boink, reads your templates before the app runs. It finds which part of the model each handler writes, and which parts of the view read it. So an event updates only the places it can change. Boink needs no virtual DOM and no signals.

Views and most functions are pure. A handler that needs the outside world takes a second parameter, [the context](/docs/boink/ctx):

<!-- with
Model : { count : I64 }
-->

```boink
<button onclick={|_, ctx| {
	ctx.log!("count was ${count.to_str()}")
	count = count + 1
}}>+</button>
```

## Where it runs

| Platform | What you get |
|---|---|
| [Web](/docs/web/getting-started) | WebAssembly in the browser, with server rendering or static files when you want them |
| [Blitz](/docs/blitz/getting-started) | Native windows from the same HTML and CSS, on Linux and Windows |
| [DVUI](/docs/dvui/getting-started) | A native UI drawn on the GPU, on Linux, Windows and macOS |
| [MacOS](/docs/macos/getting-started) | Native AppKit views on Apple silicon |
| [Mobile](/docs/mobile/getting-started) | Native views on Android and iOS |

The model and the handlers stay the same. Each platform has its own elements: HTML on the web and in Blitz, native elements on the others.

## Features

- Components with [props](/docs/boink/props), [bindable props](/docs/boink/bindable-props) and slots.
- [Tasks](/docs/boink/tasks) that wait in place, and [`{#await}`](/docs/boink/await) to show what they return.
- [Lazy lists](/docs/boink/each#lazy-lists) that mount only the rows in view.
- A <PlatformLink page="dev-mode" text="dev mode" /> that keeps your data while you edit.
- [Tests](/docs/boink/testing) without a browser, and support for VS Code and Zed.

Next, <PlatformLink page="getting-started" text="install boink and make an app" />.
