---
description: "Open modal dialogs in a Blitz window with ctx.show_modal!, close them with Escape or a button, and see their focus behavior and differences from a browser."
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
| Focus | Moves into the dialog, to its first element with `autofocus`, else to the first element that can take it |
| The page behind | Clicks reach no handler, and Tab stays in the dialog |
| Escape | Sends `cancel` to the dialog, then closes it |
| A second `show_modal!` of another dialog | Opens over the first. Escape closes the top one |

When the dialog closes, the focus returns to where it was, and the dialog gets the `close` event.

## Keep the model synchronized

A dialog can close without your code, by Escape or by a button in `<form method="dialog">`. If a field of the model records whether the dialog is open, set that field in the dialog's `onclose` handler.

## Limits of Blitz

- `::backdrop` paints only its `background-color`.
- A transform on an element around the dialog does not apply to the dialog.
- `returnValue` is not kept.

## Closing the window

A [`<boink:leave>`](/docs/boink/boink-leave) element is active while it is mounted and its condition is true. Closing the window or quitting then opens a dialog that asks "Discard unsaved changes?" with Discard and Cancel. A window with its own `on_close` handler runs that handler instead of opening the dialog.

To practice this in a small app, do the lesson [Dialogs](/tutorial/blitz/dialogs).
