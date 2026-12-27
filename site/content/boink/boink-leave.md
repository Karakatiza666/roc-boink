---
description: "The boink:leave element: ask the user before a navigation or a closed window throws away unsaved work."
---

`<boink:leave>` guards unsaved work. While it is mounted and its condition is true, the app asks before the user leaves.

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

With text in the field, closing the browser tab now asks first.

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `when` | A `Bool` expression, required | Leaving asks first while it is true |
| `holds` | `{Path}` (the default), `{Query}` or `{Fragment}` | The finest part of the URL whose change counts as leaving |

With `Path`, a change of the query only is never held, so search as you type keeps working. `Query` counts the path and the query. `Fragment` counts every change.

The element has no children. It works in any template, in an app with [routes](/docs/boink/routing) or without.

## What happens on a leave

| The user | The result |
|---|---|
| Follows a link in the app, or goes Back | The app does not move. `nav.held` has the navigation, and you show your own question |
| Closes the tab, reloads or goes to another site | The browser asks, with its own text |
| Closes the window of a desktop app (Blitz, DVUI) | A "Discard unsaved changes?" dialog. A window with its own close handler runs that instead |

Answer a held navigation with `Router.proceed!(ctx, nav)`, which goes on, or `Router.stay!(ctx, nav)`, which drops it. In a routed app this can be in the layout:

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
| Web | As above |
| Blitz, DVUI | The router's moves and the close of the window |
| Android, iOS | Holds the Back that drops the page. A push keeps the page, so it is not held. See [Native stack and Back](/docs/mobile/stack) |
| macOS | Not available: the element is the error `SUBSCRIPTION` |

No phone lets an app refuse to leave from the first screen. To keep a draft there, and after the system ends the app, store it with [`<boink:persist>`](/docs/boink/boink-persist).

## Errors

A missing `when`, another attribute or children give the error `SUBSCRIPTION`. A `holds` that is not one of the three tags, written as it is, gives `LEAVE HOLDS`. For a choice at run time, write two guards, each with its own `when`.
