---
description: "The boink:leave element: ask the user before a navigation or a closed window discards unsaved work."
---

`<boink:leave>` protects unsaved work. While it is mounted and its condition is true, the app asks the user before they leave.

```boink Draft.boink
<script lang="roc">
import core.Ctx

Model : { draft : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { draft: "" }
</script>

<main>
	<boink:leave when={draft != ""} />
	<textarea bind:value={draft}></textarea>
</main>
```

With text in the field, the browser now asks the user before it closes the tab.

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `when` | A `Bool` expression, required | While it is true, the app asks the user before they leave |
| `holds` | `{Path}` (the default), `{Query}` or `{Fragment}` | The finest part of the URL whose change counts as leaving |

With `Path`, a change of the query only is never held, so search as you type keeps working. `Query` counts the path and the query. `Fragment` counts every change.

The element has no children. It works in any template, in an app with [routes](/docs/boink/routing) or without.

## What happens on a leave

| The user | The result |
|---|---|
| Follows a link in the app, or goes Back | The app does not navigate. `nav.held` contains the navigation, and you show your own question |
| Closes the tab, reloads or goes to another site | The browser asks, with its own text |
| Closes the window of a desktop app (Blitz, DVUI, macOS) | A "Discard unsaved changes?" dialog. A window with its own close handler runs that instead |
| Quits a macOS app | The same dialog, before the app ends. Cancel keeps the app open |

Answer a held navigation with `Router.proceed!(ctx, nav)`, which continues the navigation, or `Router.stay!(ctx, nav)`, which discards it. In a routed app, you can do this in the layout:

<!-- not checked: part of a layout of a routed app -->

```boink
{#if nav.held != None}
	<p>Discard your changes?</p>
	<button onclick={|_, ctx| Router.proceed!(ctx, nav)}>Discard</button>
	<button onclick={|_, ctx| Router.stay!(ctx, nav)}>Stay</button>
{/if}
```

## Platforms

| Platform | Notes |
|---|---|
| Web | See [What happens on a leave](#what-happens-on-a-leave) |
| Blitz, DVUI | Navigation by the router, and the close of the window |
| Android, iOS | Holds the Back that removes the page. A push keeps the page, so it is not held. See [Native stack and Back](/docs/mobile/stack) |
| macOS | Navigation by the router, the close of the main window and Quit. The close button of the main window shows the dot of unsaved changes. See [windows](/docs/macos/windows#close-and-quit) |

No phone lets an app refuse to leave from the first screen. To keep a draft on that screen, and after the system ends the app, store it with [`<boink:persist>`](/docs/boink/boink-persist).

## Errors

A missing `when`, another attribute or children give the error `SUBSCRIPTION`. A `holds` that is not one of the three tags, written literally, gives `LEAVE HOLDS`. For a choice at run time, write two `<boink:leave>` elements, each with its own `when`.
