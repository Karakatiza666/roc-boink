---
description: "Give a DVUI app pages with URLs: the routes/ directory, moving between pages, history and guarded leaves."
---

A DVUI app can have pages with URLs, like a web app. The window has no address bar, but the URLs, the typed `Route` and the `Router` commands are the same. [Routing](/docs/boink/routing) explains the `routes/` directory. This page describes what a window does differently.

```sh
boink new my-app --routes --platform=dvui
cd my-app
boink dev app.roc
```

The app has these files:

| File | URL |
|---|---|
| `routes/Layout.boink` | The frame of all pages |
| `routes/Page.boink` | `/` |
| `routes/about/Page.boink` | `/about` |
| `routes/[...path]/Page.boink` | Every other URL: the not-found page |

The root layout contains the `<window>`. Each page is one element inside it. A window has no links, so buttons move between the pages:

<!-- not checked: a layout of routes/, which is no whole app -->
```boink routes/Layout.boink
<window title="Routes" size="480 320">
	<column pad="16" gap="8">
		<row gap="8">
			<button disabled={route == Index} onclick={|_, ctx| Router.push!(ctx, Route.href(Index))}>Home</button>
			<button disabled={route == About} onclick={|_, ctx| Router.push!(ctx, Route.href(About))}>About</button>
		</row>
		{@render children()}
	</column>
</window>
```

## What a window does

| Subject | In a DVUI window |
|---|---|
| Start URL | The first argument of the program, when it starts with `/`. Otherwise `/`. With dev mode: `boink dev app.roc -- /about` |
| Back and Forward | Alt+Left and Alt+Right, and the mouse buttons 4 and 5. A text field with the focus keeps Alt+Left and Alt+Right |
| History | The window keeps the history until the app ends. Back does not restore a scroll position |
| `<boink:title>` | The title of the window |
| `Router.load!` | An `http` or `https` URL opens in the system browser |
| `<a href>`, URL schemes | Not available |

## Leave with unsaved changes

[`<boink:leave>`](/docs/boink/boink-leave) holds a move of the router. In a window, it also shows a dialog at the close of the main window: "Discard unsaved changes?" with Discard and Cancel. Discard ends the app. A window with its own `onclose` handler runs that handler instead.
