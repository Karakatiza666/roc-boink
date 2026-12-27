# 2. Storage

The browser can keep small values between visits. In Boink a value you keep is a `Stored`: a name, where it lives and how it is written. You read and write it through the context.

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

`Stored.local("note", Codec.text)` names a value that stays between visits (`Stored.session` lasts until the tab closes), and `Codec.text` keeps a string as it is. `ctx.store!(stored, value, reply)` saves a value. `ctx.load!(stored, reply)` reads one, and like `get!` in the last lesson it answers through a reply: a function that turns the old model into the new one. As in the last lesson, `restore` takes the result first and returns the function of the model, `|res| |m| ...`. `store!` answers too, with a `Try` that says whether the value was kept (`Err(Quota)` when the storage is full); `|_| |m| m` ignores it.

The reply gets a `Try`. A value that was never saved gives `Err(Missing)`, and `res ?? m.note` keeps what the model already has. A value that cannot be read gives `Err(Invalid(reason))` or `Err(Failed(reason))`, and `Stored.describe` turns it into a sentence when an app wants to show it.

Notice that `init!` takes the context too. That is the place to start things when the page loads.

Type something, press Save and reload the page. Your note is back.

Boink can also keep a value of the model for you, with no `load!` and `store!` in your handlers: [Data, 5. Persist](../../data/05-persist).

## Try it

- Save on every change: add `onchange` to the textarea that calls `ctx.store!`.
- Add a "Clear" button with `ctx.forget!(note_key, |_| |m| m)`.

Next: [3. Address](../03-address)
