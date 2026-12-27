# 4. Dialogs

A dialog asks "Are you sure?" before the app does something that the user cannot undo. The HTML `<dialog>` element is the dialog, and the context opens it as a **modal**, which blocks the rest of the page.

```html
<main>
	{#if deleted}
		<p>Gone.</p>
	{:else}
		<div>
			<p>Your photos.</p>
			<button onclick={|_, ctx| {
				asking = Bool.True
				ctx.show_modal!("#confirm")
			}}>Delete</button>
		</div>
	{/if}
	<dialog id="confirm" open={asking} onclose={|_| asking = Bool.False}>
		<p>Really delete?</p>
		<button onclick={|_, ctx| {
			ctx.close_modal!("#confirm")
			deleted = Bool.True
		}}>Yes</button>
		<form method="dialog"><button>No</button></form>
	</dialog>
</main>
```

`ctx.show_modal!` takes a selector and opens that dialog on top of the page. While it is open, the focus is in the dialog, the page behind it gets no clicks, and Escape closes it. These handlers take `ctx` as a second parameter, as in [Basics, Context](../../basics/04-ctx).

`ctx.close_modal!` closes the dialog. A button inside `<form method="dialog">` closes it with no handler at all.

The dialog can close without your code, by Escape or by "No". The model therefore records in `asking` whether it is open, and `onclose` runs after each way of closing. Without this field, a test reports that the window differs from the model.

The same two calls work in a browser. On Blitz, the dialog is drawn inside your window and is not a window of the system. See [Modal dialogs](../../../site/content/blitz/dialogs.md).

## Try it

- Press Escape while the dialog is open.
- Add a field `closes : U64`, add 1 to it in `onclose` and show it. Which ways of closing raise it?

Next: [5. Keyboard](../05-keyboard)
