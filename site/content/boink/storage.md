---
description: "Keep values across starts with typed storage keys: Stored, load and store, and persist a part of the model."
---

`core.Stored` is a typed value in the app's storage: a name, an area and a codec. You choose the codec once, where you make the key, and every other place names only the key.

```roc
theme : Stored([Light, Dark])
theme = Stored.local("prefs.theme", Codec.json({}))
```

| Key | Kept |
|---|---|
| `Stored.local(name, codec)` | Across starts |
| `Stored.session(name, codec)` | Until the app quits (on the web, per tab) |

## Keep a part of the model

For settings, this is all you need. `<boink:persist>` reads the key when it mounts, then stores the value after each change:

```boink Settings.boink
<script lang="roc">
import core.Codec
import core.Ctx
import core.Stored

Model : { name : Str, note : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "friend", note: "" }

saved : Stored(Str)
saved = Stored.local("prefs.name", Codec.text)
</script>

<main>
	<boink:persist stored={saved} bind:value={name} onproblem={|p| note = Stored.describe(p)} />
	<input bind:value={name} />
	<p>Hello, {name}. {note}</p>
</main>
```

If the key is missing, the model keeps its value, so the first model value is the default. When another tab or window changes the key, the model gets the new value. Put the element in the template of the app, not inside an `{#each}`, a component use or a part of `{#await}` (the error `PERSIST`). The element needs no tasks.

## Read and write yourself

| Call | Result |
|---|---|
| `ctx.load!(key, reply)` | `Err(Missing)`, `Err(Invalid(why))` or `Err(Failed(why))` |
| `ctx.store!(key, value, reply)` | `Err(Quota)`, `Err(Unencodable(why))` or `Err(Failed(why))` |
| `ctx.forget!(key, reply)` | Removes a key |
| `ctx.stored_keys!(area, reply)`, `ctx.clear_stored!(area, reply)` | The keys of this app in an area |

The `reply` changes the model. In a task, `io.load!(key)` and `io.store!(key, value)` return the result. In a browser that blocks site data, each call gives `Failed`, and the app keeps running.

To change a value in several tabs or processes without losing a write, do the read and the write inside `io.exclusive!(name, body!)`. On Android the lock works inside one process only.

## Codecs and changes of the type

| Codec | Keeps |
|---|---|
| `Codec.json({})`, `Codec.text` | Readable text |
| `Codec.msgpack({})` | Bytes |
| `Codec.or_older(new, older, upgrade)` | Reads an old form when the new one does not read the bytes |

To add an optional field or to remove a field, you need no extra code. For a renamed field or a new meaning, use `or_older`.

## Where the values are

| Platform | `local` | Changes from outside |
|---|---|---|
| Web | `localStorage`, see [localStorage and tabs](/docs/web/storage) | Other tabs |
| Blitz, DVUI | One file, `boink-storage.json`, in the data directory | Other windows and processes |
| macOS | UserDefaults | Other processes |
| iOS | UserDefaults | Not seen |
| Android | A file in the files directory of the app | Not seen |

macOS, iOS and Android never give `Quota`. Cookies are not part of this storage.
