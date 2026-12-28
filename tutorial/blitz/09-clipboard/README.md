# 9. The clipboard and other programs

The clipboard, the web browser and notifications belong to the desktop. The platform has a call for each one, and each call runs in a task.

```html
<textarea bind:value={note}></textarea>
<button onclick={|_, ctx| ctx.run!(|io| {
	Clipboard.set_text!(io, note)
	Ok({})
})}>Copy</button>
<button onclick={|_, ctx| ctx.at(note).run!(paste!)}>Paste</button>
<button onclick={|_, ctx| ctx.at(status).run!(open!)}>Open roc-lang.org</button>
<button onclick={|_, ctx| ctx.at(status).run!(|io, w| notify!(note, io, w))}>Notify me</button>
```

```roc
paste! : Io({}), Writer(Str) => Try({}, [Canceled])
paste! = |io, note| {
	match Clipboard.text!(io) {
		Ok(text) => note.write!(|old| old.concat(text))
		Err(Empty) => {}
	}
	Ok({})
}
```

`ctx.run!` starts a task that changes nothing in the model, such as Copy. `Clipboard.text!` returns `Err(Empty)` when the clipboard has no text. A text field handles the copy and paste keys itself.

`Desktop.open!` opens a URL or a file in its default program. Never give it a value from data that you do not trust. `Desktop.notify!` takes a title and a text.

Both return `Err(OpenFailed(why))` when they fail, and the app shows `why`. On Linux they run `xdg-open` and `notify-send`, so the computer needs these programs. On Windows, `Desktop.notify!` always fails, because it is not supported there.

To run a program and read its output, use `pf.Process`, which [Files and programs](../../../site/content/blitz/system.md) describes.

## Try it

- Press Copy, then Paste. The note contains its text twice.
- Click in the note and press Ctrl+A and then Ctrl+C. Press Paste.

Next: [10. Keep settings](../10-settings)
