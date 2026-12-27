# 10. Keep settings

The model starts from `init!` at each start of the app. To keep a setting, store it. `Stored.local` names a value that stays on the computer, and `<boink:persist>` keeps a field of the model in it.

```html
<script lang="roc">
import core.Codec
import core.Ctx
import core.Stored

Model : { size : U64, problem : Str }

size_key : Stored(U64)
size_key = Stored.local("size", Codec.json({}))

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { size: 16, problem: "" }
</script>

<main>
	<boink:persist stored={size_key} bind:value={size} onproblem={|p| problem = Stored.describe(p)} />
	<button disabled={size <= 10} onclick={|_| size = size - 2}>Smaller</button>
	<button disabled={size >= 40} onclick={|_| size = size + 2}>Bigger</button>
	<p style:font-size={"${size.to_str()}px"}>Text of {size} px</p>
	<p>{problem}</p>
```

`<boink:persist>` draws nothing. When it is mounted, it reads the stored value into `size`. A first start has no stored value, so the 16 from `init!` stays. After each change of `size`, it stores the new value. `onproblem` gets the problem when the value cannot be read or written.

`Codec.json({})` states how the value is written. On Blitz the values are in the file `boink-storage.json` in the data directory of the app. On Linux that is `~/.local/share/NAME`, where `NAME` is the name of the executable. A renamed executable looks in another directory.

[Web, Storage](../../web/02-storage) shows `ctx.load!` and `ctx.store!`, which also work here. Use them when a button decides when to save.

## Try it

- Run `boink build --output=fonts app.roc`, then `./fonts`. Press Bigger, close the window and start it again.
- Use `Stored.session` instead of `Stored.local`, build and repeat. The size is 16 at each start.

Next: [11. Images in the program](../11-images)
