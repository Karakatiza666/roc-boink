---
description: Boink is a multi-platform UI framework for Roc. You write HTML-like declarative templates, and boink compiles them into optimized apps for the web, the desktop and the phone.
---
<script lang="roc" component>
import Demo
import LiveCounter
import PlatformLink

Binds : { demo : Demo.State }
</script>

Boink is a multi-platform UI framework for [Roc](https://roc-lang.org). You write views in a `.boink` file: the HTML-like template language that uses Roc for logic. Boink views follow a simple paradigm: the state renders into a view, the view declares user events, and user events change the state.

With Boink you use the same language to create websites, native desktop and phone apps.

## A component

This is a complete component, `Counter.boink`. The script declares the data of the page and its start value. The markup shows the data.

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

`count` is a field in the model. The handler `|_| count = count + 1` changes the field, and Boink puts the new number into the `<b>`. When `count` passes 9, the `<p>` appears. Boink changes nothing else on the page.

There are no messages to define and no update function to write.

## How it works

The `boink` compiler reads your template files before the app runs. It finds which part of the model each event handler writes, and which parts of the view read it, so an event updates only the places it can change. Boink uses neither virtual DOM nor Signals: this fine-grained reactivity mechanism is named Precompiled Hole Tracking. It trades the runtime overhead of Singals for a compile-time analysis, reducing runtime overhead and avoids using wrapper objects to store the application state.

Views and most functions are pure. A handler that needs an async action takes a second parameter, [the context](/docs/boink/ctx):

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
| [Web](/docs/web/getting-started) | WebAssembly in the browser, with server rendering, hydration or static files when you want them |
| [Blitz](/docs/blitz/getting-started) | Native windows from the same HTML and CSS, on Linux and Windows |
| [DVUI](/docs/dvui/getting-started) | A native UI drawn on the GPU, on Linux, Windows and macOS |
| [MacOS](/docs/macos/getting-started) | Native AppKit views on Apple silicon |
| [Mobile](/docs/mobile/getting-started) | Native views on Android and iOS |

The model and the handlers stay the same. Each platform has its own elements: HTML on the web and in Blitz, native elements on the others.

## Features

- Components with [props](/docs/boink/props), [bindable props](/docs/boink/bindable-props) and slots.
- [Tasks](/docs/boink/tasks) that wait in place, and [`{#await}`](/docs/boink/await) to show the result.
- [Lazy lists](/docs/boink/each#lazy-lists) that mount only the rows in view.
- A <PlatformLink page="dev-mode" text="dev mode" /> that keeps your data while you edit.
- [Tests](/docs/boink/testing) without a browser, and support for VS Code and Zed.

Next, <PlatformLink page="getting-started" text="install boink and make an app" />.
