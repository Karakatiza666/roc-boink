# 5. Persist

This lesson keeps a part of the model across page reloads with one element. In [Storage](../../web/02-storage) you loaded a value in `init!` and stored it from a button. When a part of the model should survive a reload, one element can both load and store it.

```html
<script lang="roc">
import core.Codec
import core.Ctx
import core.Stored

Settings : { name : Str, size : U64 }

Model : { settings : Settings, clicks : U64, problem : Str }

settings_key : Stored(Settings)
settings_key = Stored.local("settings", Codec.json({}))

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { settings: { name: "you", size: 20 }, clicks: 0, problem: "" }
</script>

<main>
	<boink:persist stored={settings_key} bind:value={settings} onproblem={|p| problem = Stored.describe(p)} />
```

`<boink:persist>` draws nothing. It has three attributes, and all are required:

- `stored` is the same kind of key as in the Storage lesson. `Codec.json({})` writes the whole record as JSON.
- `bind:value` is the part of the model to keep.
- `onproblem` gets the problem when a value cannot be read or written. `Stored.describe` turns it into a sentence.

When the page opens, a stored value replaces the one from `init!`. If nothing is stored, the value from `init!` stays, so `init!` is the place for defaults. After that, every change of `settings` is stored. No handler has to do it.

Change the name, press "Bigger" and "Clicked" a few times, and reload. The name and the size are back. The clicks are 0 again, because `clicks` is not in `settings`. So the design question here is what should last. Put that in one record, and leave the rest out.

It also follows changes from other tabs. To see this, open the page twice and change the name in one of them.

When you want to decide yourself when to save, such as with a Save button, use `ctx.store!` and `ctx.load!`. The guide has [the rules for both](../../../docs/GUIDE.md#storage).

## Try it

- Use `Stored.session` instead of `Stored.local`. The value survives a reload, but a new tab starts with the defaults.
- After you have stored something, add a field `dark : Bool` to `Settings` and to `init!`. The old value has no `dark`, so Boink cannot read it. The page shows the problem and uses the defaults. The next change stores the value with the new field.

Next: [6. Workers](../06-workers)
