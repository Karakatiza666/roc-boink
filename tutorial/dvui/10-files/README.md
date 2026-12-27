# 10. Files

A desktop app reads and writes files that the user picks. The disk and the dialog take time, so both belong in a **task**, which is a function that can wait. The window continues to work while the task waits.

The platform has the module `pf.File`. `pf` is the name of the platform in `app.roc`:

```roc
import core.Io
import pf.File
```

```roc
open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	match File.pick_open!(io, "Open", []) {
		Ok(Picked(path)) =>
			match File.read_text!(io, path) {
				Ok(text) => io.write!(|_| { text, status: "Opened ${path}" })
				Err(_) => io.write!(|m| { ..m, status: "Could not read ${path}" })
			}
		Ok(Dismissed) => {}
		Err(_) => io.write!(|m| { ..m, status: "No file chooser" })
	}
	Ok({})
}
```

`File.pick_open!` shows the file dialog of the system and waits for the choice. The answer is `Picked(path)`, or `Dismissed` when the user closes the dialog. `File.read_text!` reads the file, and `io.write!` changes the model. `io : Io(Model)` is what lets a task write the whole model. `save!` has the same form, and it gets the text with `io.read!`.

A handler starts a task with `ctx`:

```html
<button id="open" onclick={|_, ctx| ctx.first!("file", open!)}>Open</button>
<button id="save" onclick={|_, ctx| ctx.first!("file", save!)}>Save as</button>
```

While a task with the key `"file"` runs, `ctx.first!` starts no other one. So a second click opens no second dialog.

On Linux the dialog needs a desktop portal or `zenity`. Run the app in your project as in [lesson 1](../01-first-window).

## Try it

- Open a text file, change the text and save it under a new name.
- Replace the `[]` of `pick_open!` with `[{ label: "Text", extensions: ["txt", "md"] }]`. The dialog offers only these files.
- Add `onfiles={|paths| status = paths}` to the `<column>`. Drop files on the window: the status shows their paths, one on each line.

Next: [11. Images](../11-images)
