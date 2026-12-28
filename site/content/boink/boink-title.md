---
description: "The boink:title element: set the title of the browser tab, the window or the screen from the model."
---

`<boink:title>` sets the title of the app: the browser tab, the window or the screen. Its text can have holes, `{expr}`, and the title follows the model.

```boink Inbox.boink
<script lang="roc">
import core.Ctx

Model : { unread : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { unread: 3 }
</script>

<main>
	<boink:title>Inbox ({unread})</boink:title>
	<button onclick={|_| unread = unread + 1}>New mail</button>
</main>
```

## What it takes

It takes no attributes. Its content is text and `{holes}` only: no elements and no blocks. Anything else is the error `SUBSCRIPTION`.

Put a block around the element, not inside it:

<!-- with
Model : { editing : Bool, name : Str }
-->

```boink
<boink:title>Notes</boink:title>
{#if editing}
	<boink:title>Editing {name}</boink:title>
{/if}
```

## Which title shows

You can write it in any template and any block. The last one mounted, in document order, shows. When it is removed, the one before it shows again. So a layout can give a default, and a page or a dialog can replace it. With no `<boink:title>` mounted, the platform keeps its own title.

## Platforms

| Platform | What gets the title |
|---|---|
| Web | `document.title`. The new title is also announced to screen readers |
| Blitz, DVUI, macOS | The title of the window |
| Android, iOS | The bar of the screen: see [Native stack and Back](/docs/mobile/stack) |

A [static export](/docs/web/static-export) writes the title into the `<title>` of each page. A server renderer of your own gets it from `Html.title_of`: see [Server rendering](/docs/web/ssr).

On the web, [`<boink:head>`](/docs/web/boink-head) sets the description and other tags of the page's head.
