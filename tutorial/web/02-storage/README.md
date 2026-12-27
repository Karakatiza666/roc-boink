# 2. Storage

The browser can keep small values between visits. In Boink, you describe such a value with a `Stored`. It has a name, a place where the value is kept and the way it is written. You read and write it through the context.

```html
<script lang="roc">
import core.Ctx
import core.Stored
import core.Codec

Model : { note : Str }

note_key : Stored(Str)
note_key = Stored.local("note", Codec.text)

restore : Try(Str, Stored.ReadErr) -> (Model -> Model)
restore = |res| |m| { note: res ?? m.note }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.load!(note_key, restore)
	{ note: "" }
}
</script>

<main>
	<textarea bind:value={note}></textarea>
	<button onclick={|_, ctx| ctx.store!(note_key, note, |_| |m| m)}>Save</button>
</main>
```

`Stored.local("note", Codec.text)` names a value that stays between visits (`Stored.session` lasts until the tab closes). `Codec.text` keeps a string as it is. `ctx.store!(stored, value, reply)` saves a value. `ctx.load!(stored, reply)` reads one. Like the request in the last lesson, it passes the result to a reply. The reply returns a function from the old model to the new one. As in the last lesson, `restore` takes the result first and returns the function of the model, `|res| |m| ...`. `store!` also passes a `Try` to its reply, which tells whether the value was kept. The `Try` is `Err(Quota)` when the storage is full. The reply `|_| |m| m` ignores it.

The reply of `load!` gets a `Try`. A value that was never saved gives `Err(Missing)`, and `res ?? m.note` keeps what the model already has. A value that cannot be read gives `Err(Invalid(reason))` or `Err(Failed(reason))`, and if your app shows the error, `Stored.describe` turns it into a sentence.

Notice that `init!` takes the context too. That is the place to start things when the page loads.

Type something, press Save and reload the page. Your note is back.

Boink can also keep a value of the model for you, with no `load!` and `store!` in your handlers. See [Data, 5. Persist](../../data/05-persist).

## Try it

- To save on every change, add an `onchange` to the textarea that calls `ctx.store!`.
- Add a "Clear" button with `ctx.forget!(note_key, |_| |m| m)`.

Next: [3. Address](../03-address)
