# 8. Keep settings

The model is new at each start. A `Stored` value stays: on macOS, Boink writes it to the user defaults of the app.

```roc
name_key : Stored(Str)
name_key = Stored.local("name", Codec.text)

restore : Try(Str, Stored.ReadErr) -> (Model -> Model)
restore = |res| |_m| {
	name = res ?? ""
	{ name, saved: name }
}

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.load!(name_key, restore)
	{ name: "", saved: "" }
}
```

`Stored.local("name", Codec.text)` names a value and says how to write it. `ctx.load!` reads it and passes the result to `restore`. A value that was never saved gives an error, so `res ?? ""` uses an empty name.

```html
	<form spacing={8} onsubmit={|_, ctx| {
		saved = name
		ctx.store!(name_key, name, |_| |m| m)
	}}>
		<text-field bind:value={name} placeholder="Your name" width={Fill} />
		<button submit role={Default}>Save</button>
	</form>
```

`ctx.store!` saves the value. The last argument gets the result of the write, and `|_| |m| m` ignores it. The "Forget" button calls `ctx.forget!`, which removes the value.

The calls are the same as in the [web lesson on storage](../../web/02-storage). Only the place differs.

## Try it

- Save a name, quit with Command-Q and start the app again.
- Click "Forget", then start the app again.

Next: [9. Motion](../09-motion)
