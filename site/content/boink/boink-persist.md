---
description: "The boink:persist element: keep a value of the model in the app's storage, so that it is there at the next start."
---

`<boink:persist>` keeps a value of the model in the app's storage. The value is there again after a reload or a restart.

```boink Settings.boink
<script lang="roc">
import core.Codec
import core.Ctx
import core.Stored

Settings : { name : Str, size : U64 }

Model : { settings : Settings, problem : Str }

settings_key : Stored(Settings)
settings_key = Stored.local("settings", Codec.json({}))

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { settings: { name: "you", size: 20 }, problem: "" }
</script>

<main>
	<boink:persist stored={settings_key} bind:value={settings} onproblem={|p| problem = Stored.describe(p)} />
	<input bind:value={settings.name} />
	<p style:font-size={"${settings.size.to_str()}px"}>Hello, {settings.name}!</p>
	<p>{problem}</p>
</main>
```

## Attributes

All three are required.

| Attribute | Value | Meaning |
|---|---|---|
| `stored` | A `Stored(a)` key | The name, the area and the codec. The key is built once, so it cannot read the model |
| `bind:value` | A path of the model | The value to keep |
| `onproblem` | `{\|p\| ...}` | Runs when a read or write fails. `p` is a `Stored.Problem`. It can change the model, and has no `Ctx` |

`Stored.local(name, codec)` keeps the value across starts. `Stored.session(name, codec)` keeps it until the tab or the app closes. See [Storage](/docs/boink/storage) for the codecs and for changes of the stored type.

## What it does

- When it mounts, it reads the key. A stored value replaces the model's value.
- A missing key keeps the model's value and writes nothing. So the first value of the model is the default.
- After each change of the value, it stores the new value.
- When another tab or process changes the key, the value goes into the model. When another tab removes it, `onproblem` gets `Removed` and the model keeps its value.

It stops when its block is removed.

## Where you can put it

Put it in the template of an app. It cannot be in an `{#each}`, in the content of a component use or in a part of an `{#await}`, because it keeps one path for as long as it is mounted. A wrong place, a missing attribute or children give the error `PERSIST`.

## Platforms

It works on every platform, and on the web it needs no [JSPI](/docs/boink/tasks). On the web the values are in `localStorage` or `sessionStorage`. A desktop or phone app keeps them in its own storage. On Android the `session` values are lost when the system ends the app in the background.

A server render and a static export cannot read the stored values. The page shows the first state of the model, and then the app reads the key.
