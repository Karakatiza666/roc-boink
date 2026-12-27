# 8. Files

A desktop app can read and write any file that the user picks. These calls wait for the user and the disk, so they run in a task, as in [Basics, Await](../../basics/13-await).

This is the task that opens a file:

```roc
open! : Io({}), { text : Writer(Str), status : Writer(Str) } => Try({}, [Canceled])
open! = |io, w| {
	match File.pick_open!(io, "Open a file", filters) {
		Ok(Picked(path)) =>
			match File.read_text!(io, path) {
				Ok(content) => {
					w.text.write!(|_| content)
					w.status.write!(|_| "Opened ${path}")
				}
				Err(_) => w.status.write!(|_| "Cannot read ${path}")
			}
		Ok(Dismissed) => {}
		Err(_) => w.status.write!(|_| "Cannot show the file dialog")
	}
	Ok({})
}
```

The buttons start the tasks:

```html
<button onclick={|_, ctx| ctx.at(text, status).run!(open!)}>Open</button>
<button onclick={|_, ctx| ctx.at(status).run!(|io, w| save!(text, io, w))}>Save</button>
```

`ctx.at` names the fields that a task may change. The task gets a **writer** for each of them, and `write!` applies a function to the field. With one field the task gets that writer, and with two it gets a record of writers.

`File.pick_open!` shows the dialog of the system and returns `Picked(path)` or `Dismissed`. On Linux this needs a desktop portal or `zenity`. `File.pick_save!` also takes a name to suggest. Save passes `text` to its task, which writes the text that the field had at the click.

A filter such as `filters` limits the dialog to some file endings. [Programs and files](../../../site/content/blitz/system.md) lists the other calls of `pf.File`.

## Try it

- Type a line, press Save and pick a name. Change the text, then press Open and pick the same file.
- Press Save and close the dialog. The line below the field does not change.

Next: [9. The clipboard and other programs](../09-clipboard)
