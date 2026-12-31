---
description: "Folders, remembered files and app files with core.Files: list and write in a folder, keep access over launches, show and open files."
---

`core.Files` works with folders, with files that the app keeps access to, and with files that the app makes. Every call runs in a [task](/docs/boink/tasks) and takes its `io`.

A file or a folder is a handle: the `U32` id of a picked file (`Io.FileInfo.id`). The calls for picked files, such as `io.read_file!` and `io.release_file!`, work on it. No call takes a path of the system.

## Folders

```roc
import core.Files

export! = |io, report| {
	dir = Files.pick_folder!(io)?
	Files.make_folder_in!(io, dir, "reports")?
	Files.write_in!(io, dir, "reports/today.txt", report)?
	entries = Files.list!(io, dir)?
	io.write!(|m| { ..m, entries })
	Ok({})
}
```

| Call | What it does |
|---|---|
| `Files.pick_folder!(io)` | Asks the user for a folder. `Dismissed` when the user closes the panel |
| `Files.list!(io, dir)` | The entries of `dir`: `name`, `kind` (`File` or `Folder`), `size` in bytes and `modified_ms` since the epoch |
| `Files.file_in!(io, dir, path)` | A handle of a file in the folder |
| `Files.folder_in!(io, dir, path)` | A folder in the folder |
| `Files.write_in!(io, dir, path, bytes)` | Writes a file. The write is atomic: a failure or a cancel keeps the old file |
| `Files.delete_in!(io, dir, path)` | Deletes a file, a link or an empty folder |
| `Files.make_folder_in!(io, dir, path)` | Makes a folder and its missing parents |

A `path` is relative to the folder, with `/` between the names. A path with `..`, a leading `/` or a NUL is `Denied`. A symbolic link that leads out of the folder is `Denied` too, and `list!` leaves it out. So the app cannot leave the folder.

`Files.folder(id)` gives the folder of a handle, and `Files.id(dir)` gives the handle of a folder.

## Pick a folder with a button

On MacOS, `<file-button folder="true">` opens a panel that picks one folder. The `files` event has one file with the mime type `inode/directory`. `Files.folder(file.id)` gives its folder.

```html
<file-button folder="true" onfiles={|ev, ctx| {
	for file in Ctx.picked(ev).files {
		dir = Files.folder(file.id)
		ctx.run!(|io, w| export!(io, w, dir))
	}
}}>Choose Folder…</file-button>
```

## Keep access over launches

A handle ends when the app quits. `Files.remember!(io, id)` gives a token that you can [store](/docs/boink/storage). At the next launch, `Files.recall!(io, token)` gives a new handle: `{ id, name, moved }`. `moved` is true when the file was moved or renamed. A token that the host does not know is `Forgotten`. `Files.forget!(io, token)` drops the access.

For a remembered folder, use `Files.folder(id)`.

## App files and the file manager

| Call | What it does |
|---|---|
| `Files.make!(io, name, bytes)` | Makes a file of the app, in its caches, and gives its handle. `name` is a file name, not a path |
| `Files.reveal!(io, id)` | Shows the file in the file manager |
| `Files.preview!(io, id)` | Shows a preview of the file (Quick Look on MacOS) |
| `Files.open!(io, id)` | Opens the file in its default app |

## Drag a file out

On MacOS, `<drag-source>` lets the user drag a file of the app to Finder or another app. `file` is a handle: a picked file, or one of `Files.make!`.

```boink
<drag-source file={report} ondragged={|_| saved = "Dragged"}>
	<text>Report.pdf</text>
</drag-source>
```

| Rule | Detail |
|---|---|
| Child | One element. It gets no clicks and no pointer events, because a drag starts on it |
| `dragged` | Sent when the drop ended in another place. A canceled drag sends nothing |
| Released handle | No drag starts |
| Grants | With [`grants`](/docs/boink/grants), it needs `Grant.files` |

## Paste files, pictures and text

On MacOS and the web, `<boink:paste>` gets a paste that no text field takes. A focused text field or text area pastes by itself. If more than one `<boink:paste>` is mounted, the newest one gets the paste.

```html
<boink:paste on={|p| match p {
	Files(got) => { names = got.files.map(|f| f.name) },
	Text(text) => { note = text },
	TooLarge => { note = "too large" },
}} />
```

The event has the type `Files.Pasted`:

| Value | When |
|---|---|
| `Files({ files, refused })` | Copied files, or a picture. A picture is one file `Pasted picture.png`. On MacOS, `refused` counts the files over the limit of 64 handles. On the web it is 0 |
| `Text(text)` | A text of at most 1 MiB |
| `TooLarge` | A longer text |

`Files.pasted(event)` is the decoder of this event.

## Files opened from Finder

On MacOS, `<boink:open>` gets the files that Finder opens with the app, or that the user drops on the Dock icon. The handler gets the same record as `Ctx.picked`: `{ files, refused }`.

```html
<boink:open on={|got| opened = got.files} />
```

The host keeps the files that arrive while no `<boink:open>` is mounted, for example when the open starts the app. It keeps at most 64. Finder offers the app only for the document types of its `Info.plist`.

On macOS, with [`grants`](/docs/boink/grants), `<boink:paste>` and `<boink:open>` need `Grant.files`. Without it, the app stops when the element mounts. The web does not check elements.

## Errors

| Error | Meaning |
|---|---|
| `Dismissed` | The user closed the panel |
| `Gone` | The handle was released, or the file is not there |
| `Denied(why)` | The path leaves the folder, or the system refuses |
| `NotGranted` | The app, or this `io`, may not use files |
| `NotHere(why)` | This platform does not have the call |
| `Failed(why)` | Another failure |
| `Canceled` | The task was canceled |

With [`grants`](/docs/boink/grants), every call needs `Grant.files`.

## Where it works

| Platform | `core.Files` |
|---|---|
| MacOS | folders (`pick_folder!` to `make_folder_in!`), `<file-button folder>`, `remember!`, `recall!`, `forget!` and `make!`. `reveal!` (in Finder), `preview!` (Quick Look) and `open!`. `<boink:paste>` and `<boink:open>`. `<drag-source>` |
| Web | `<boink:paste>`. The calls give `NotHere`, and boink refuses `<boink:open>`. No `<drag-source>` |
| Blitz and DVUI | no. Use the paths of `pf.File`. boink refuses `<boink:paste>`, `<boink:open>` and `<drag-source>` |
| iOS and Android | no. boink refuses `<boink:paste>`, `<boink:open>` and `<drag-source>` |
