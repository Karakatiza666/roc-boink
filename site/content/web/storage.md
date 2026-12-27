---
description: "Learn where the browser stores values, how tabs share them and what can go wrong."
---

[Storage](/docs/boink/storage) explains typed keys, codecs, reads, writes and `<boink:persist>`. This page describes what the browser adds.

| Key | Where it is | How long |
|---|---|---|
| `Stored.local` | `localStorage` | Until the user or the browser removes it |
| `Stored.session` | `sessionStorage` | One tab. A tab that you open from it gets a copy |

A site from `boink build` puts its base path in front of each name, so `/docs/` and `/shop/` on one origin do not share stored values. The prefix does not change with a build, so a new deploy keeps the data.

## Other tabs

When another tab changes a key, a `<boink:persist>` of that key puts the new value into the model.

```boink Theme.boink
<script lang="roc">
import core.Ctx
import core.Stored
import core.Codec

Model : { note : Str, problem : Str }

note_key : Stored(Str)
note_key = Stored.local("note", Codec.text)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { note: "", problem: "" }
</script>

<main>
	<boink:persist stored={note_key} bind:value={note} onproblem={|p| problem = Stored.describe(p)} />
	<input bind:value={note} />
	<p>{problem}</p>
</main>
```

Open the page in two tabs and type in one of them.

For a read and then a write that two tabs must not do at the same time, use `io.exclusive!(name, body!)` in a task.

## What can go wrong

| Answer | When |
|---|---|
| `Err(Quota)` | The store is full |
| `Err(Failed(why))` | The browser blocks site data. Every operation returns this error, and the app continues to run |

A browser may remove stored data when space is short. `ctx.durable_storage!(reply)` requests that the browser keep the data. It answers `Ok(Bool.False)` when the browser refuses.

Do not keep secrets in storage, because any script of the same origin can read them.
