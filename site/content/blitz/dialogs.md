---
description: "Modal dialogs in a Blitz window: ctx.show_modal!, closing with Escape or a button, focus, and what differs from a browser."
---

A `<dialog>` opens as a modal with `ctx.show_modal!` and closes with `ctx.close_modal!`. Both take a CSS selector, and act after the update. The same calls work on the web.

```boink Photos.boink
<script lang="roc">
import core.Ctx

Model : { deleted : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { deleted: Bool.False }
</script>

<main>
	{#if deleted}
		<p>Gone.</p>
	{:else}
		<button onclick={|_, ctx| ctx.show_modal!("#confirm")}>Delete</button>
	{/if}
	<dialog id="confirm">
		<p>Really delete?</p>
		<button onclick={|_, ctx| {
			ctx.close_modal!("#confirm")
			deleted = Bool.True
		}}>Yes</button>
		<form method="dialog"><button>No</button></form>
	</dialog>
</main>
```

The dialog is drawn in your window. It is not a window of the operating system.

## While it is open

| Point | What happens |
|---|---|
| Focus | Goes into the dialog: its first element with `autofocus`, else the first that can take it |
| The page behind | Clicks reach no handler, and Tab stays in the dialog |
| Escape | Sends `cancel` to the dialog, then closes it |
| A second `show_modal!` of another dialog | Opens over the first. Escape closes the top one |

When the dialog closes, the focus returns to where it was, and the dialog gets `close`.

## Keep the model in step

A dialog can close without your code: by Escape or by a button in `<form method="dialog">`. If the model has a field that says whether it is open, set it in the dialog's `onclose` handler.

## Limits of Blitz

- `::backdrop` paints only its `background-color`.
- A transform on an element around the dialog does not apply to the dialog.
- `returnValue` is not kept.

## Closing the window

While a [`<boink:leave>`](/docs/boink/boink-leave) guard holds, closing the window or quitting asks "Discard unsaved changes?" with Discard and Cancel.
