# 9. Dialogs and toasts

A dialog asks the user a question, and a toast is a short message in a corner. Neither one has an "open" call. Each is an element that the model mounts, so the model always says what is on the screen.

The field `doomed` holds the note that the user wants to delete. The dialog is mounted while it is not empty:

```html
{#if doomed != ""}
	<dialog ondismiss={|_| doomed = ""}>
		<column pad="12" gap="12">
			<label>Delete "{doomed}"?</label>
```

A `<dialog>` is **modal**: the window behind it turns gray and takes no input. Escape or a click on the gray area sends `ondismiss`, and the handler decides what that means. Here it clears `doomed`, which removes the dialog. The dialog draws no title bar, so a `<label>` states the question. `boink check` refuses `title` on a `<dialog>`.

The Delete button of the dialog removes the note and sets `message`. The toast shows that text:

```html
<toasts>
	{#if message != ""}
		<boink:effect at={message} key={message} run={hide!} />
		<row class="toast">
			<label>{message}</label>
		</row>
	{/if}
</toasts>
```

The children of `<toasts>` float above the bottom right corner of the window. A toast does not close itself. Here `<boink:effect>` runs the task `hide!` while the toast is mounted:

```roc
hide! : Io({}), Writer(Str) => Try({}, [Canceled])
hide! = |io, message| {
	io.sleep!(3_000)?
	message.write!(|_| "")
	Ok({})
}
```

`at={message}` gives the task a writer for `message`. When `key={message}` changes, Boink cancels the task and starts a new one, so each new text stays for 3 seconds. See [Data, 3. Effects](../../data/03-effects).

Run it in your project as in [lesson 1](../01-first-window).

## Try it

- Add `tooltip="Removes the note"` to the Delete button of the rows. Rest the pointer on one.
- Add `about : Bool` to the model, and `about: Bool.False` in `init!`. Then add a `<popover open={about} ondismiss={|_| about = Bool.False}>` with a button that sets `about = !about` and an `<overlay_body>` with a label. The box opens below the button.
- Open the dialog and press Escape.

Next: [10. A second window](../10-windows)
