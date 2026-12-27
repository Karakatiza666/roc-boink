# 3. Dialogs

This lesson shows how to open a dialog with the HTML `<dialog>` element, for example to ask "Are you sure?". The context can open the dialog as a modal.

```html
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
		<div>
			<p>Your photos.</p>
			<button onclick={|_, ctx| ctx.show_modal!("#confirm")}>Delete</button>
		</div>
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

`ctx.show_modal!` takes a selector and opens that dialog on top of the page. While it is open, the rest of the page ignores clicks and Tab, the focus is inside the dialog, and Escape closes it.

These handlers take `ctx` as a second parameter, so they can use effects, such as opening a dialog. You met that in lesson 4 of the basics. `ctx.close_modal!` closes the dialog again, and the same handler also writes to the model.

A button inside `<form method="dialog">` closes the dialog with no handler at all.

The same two calls work in a browser, so this page is not desktop-only. On the desktop, Blitz draws the dialog in your window. It is not a popup of the operating system.

## Try it

- Add a second dialog and open it from a button inside the first one.
- Press Escape while the dialog is open.

Next: [4. Keyboard](../04-keyboard)
