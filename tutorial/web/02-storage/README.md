# 2. Storage

The browser can keep small strings between visits. In Boink you read and write them through the context.

```html
restore : Try(Str, [Missing]) -> (Model -> Model)
restore = |res| |m| { note: res ?? m.note }

init! = |_args, ctx| {
	ctx.storage_get!("note", restore)
	{ note: "" }
}

<textarea bind:value={note}></textarea>
<button onclick={|_, ctx| ctx.storage_set!("note", note)}>Save</button>
```

`ctx.storage_set!(key, value)` saves a string. `ctx.storage_get!(key, reply)` reads one, and like `get!` in the last lesson it answers through a reply: a function that turns the old model into the new one.

The reply gets a `Try`. A key that was never saved gives `Err(Missing)`, and `res ?? m.note` keeps what the model already has.

Notice that `init!` takes the context too. That is the place to start things when the page loads.

Type something, press Save and reload the page. Your note is back.

## Try it

- Save on every change: add `onchange` to the textarea that calls `storage_set!`.
- Add a "Clear" button with `ctx.storage_remove!("note")`.

Next: [3. Address](../03-address)
