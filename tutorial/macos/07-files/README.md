# 7. Files

A macOS app reads only the files that the user gives it. The app gets a number for each file, and reads the bytes in a task.

```html
	<file-button types="txt,md" onfiles={|e, ctx| {
		ctx.release_file!(file)
		model = pick(model, e)
	}}>Choose a file…</file-button>
	<drop-zone types="txt,md" padding={All(24)} onfiles={|e, ctx| {
		ctx.release_file!(file)
		model = pick(model, e)
	}}>
		<text text-align={Center} color={SecondaryLabel}>Or drop a text file here</text>
	</drop-zone>
```

`<file-button>` opens the file dialog of macOS. `<drop-zone>` takes files that the user drags onto it. Both send `files`. `types` lists the file extensions that they take.

```roc
pick : Model, Str -> Model
pick = |m, event|
	match Ctx.picked(event).files.first() {
		Ok(f) => { file: f.id, name: f.name }
		Err(_) => m
	}
```

`Ctx.picked` turns the event into a record. Its `files` have an `id`, a `name`, a `size` and a `mime` type.

```roc
count! : U32, Io({}) => Try(U64, [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
count! = |file, io| {
	bytes = io.read_file!(file)?
	Ok(bytes.keep_if(|b| b == '\n').len())
}
```

`io.read_file!` gives the bytes of the file. The task counts the newline bytes, and `{#await}` shows the result, as in [Await](../../basics/13-await). The `{:catch _}` part shows a file that cannot be read.

An app can hold at most 64 files at a time. `ctx.release_file!` gives back the old one.

## Try it

- Add `csv` to both `types` lists.
- Count the bytes that are equal to `' '` and show the number of spaces.

Next: [8. Keep settings](../08-settings)
