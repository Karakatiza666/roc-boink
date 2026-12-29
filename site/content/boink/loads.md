---
description: "Declare a value from a server in one line, keep it in a typed cache, and show it with {#await}."
---

A **load** is a value that a task gets, for example from a server. It is kept in a cache in the model, so two parts of the page share it. For the same reason, a value that you saw before shows at once. You declare it in one line of the script.

```boink User.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Loaded

User : { id : U64, name : Str }

Model : { user_id : U64, users : Loaded(U64, User, Http.Error) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { user_id: 1, users: Loaded.empty({ keep: 50, max_age: 60_000 }) }

get_user! : U64, Io({}) => Try(User, Http.Error)
get_user! = |id, io| Http.get("/api/users/${id.to_str()}").send!(io, Http.as_json({}))

user = users.at(user_id).from(get_user!)
</script>

<main>
	{#await user}
		<p>Loading</p>
	{:then u}
		<h1>{u.name}</h1>
	{:catch e}
		<p>{Http.message(e)}</p>
	{/await}
	<button onclick={|_| users = user.reload()} disabled={user.loading()}>Reload</button>
	<button onclick={|_| user_id = user_id + 1}>Next</button>
</main>
```

| Part | What it is |
|---|---|
| `users : Loaded(U64, User, Http.Error)` | The cache, with the types of the key, the value and the error |
| `Loaded.empty({ keep, max_age })` | `keep`: about how many entries stay. `max_age`: the ms after which a value is loaded again at the next mount |
| `users.at(user_id).from(get_user!)` | "The entry `user_id` of `users`, from `get_user!`" |
| `{#await user}` | A **mount**. It keeps the entry loaded while it is mounted |

The function after `.from` reads its key and nothing of the model. Put each value that changes the result into the key.

## What the name gives

| In the markup | Gives |
|---|---|
| `user` | The state: `Idle`, `Loading`, `Ready(value)` or `Failed(error)` |
| `user.loading()`, `user.problem()` | Whether a load runs, and the error of the last one |
| `user.reload()`, `user.update(f)`, `user.set(value, time)`, `user.cancel()` | A new cache. Assign it: `users = user.reload()` |

Reading a load starts nothing. `{#await user}` or `{@load user}` mounts it. `{@load user}` has no parts: use it when only an attribute or a function reads the value, or to load before the user asks. When nothing mounts a load that a file reads, `boink check` warns `LOAD NOT MOUNTED`. Two mounts of one key send one request.

`{#await}` shows the pending part only while there is no value. When a reload fails, the old value stays on screen. Show `user.problem()` if the user must know.

## A key that waits

In a key, `user.ready()?` gives the value of `user`. While `user` has no value, the key has none. The second load then waits for the first:

```boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Loaded

User : { id : U64, name : Str }

Model : { user_id : U64, users : Loaded(U64, User, Http.Error), lists : Loaded(U64, List(Str), Http.Error) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	user_id: 1,
	users: Loaded.empty({ keep: 50, max_age: 60_000 }),
	lists: Loaded.empty({ keep: 50, max_age: 60_000 }),
}

user = users.at(user_id).from(
	|id, io| Http.get("/api/users/${id.to_str()}").send!(io, Http.as_json({})),
)

projects = lists.at(user.ready()?.id).from(
	|id, io| Http.get("/api/users/${id.to_str()}/projects").send!(io, Http.as_json({})),
)
</script>

<main>
	{#await projects}
		<p>Loading</p>
	{:then names}
		<p>{names.len()} projects</p>
	{:catch e}
		<p>{Http.message(e)}</p>
	{/await}
</main>
```

One `{#await projects}` also mounts `user`. A key that is `Idle`, such as `users.at(picked ? |_| Idle)`, means "nothing is selected".

## The cache

| Call | Does |
|---|---|
| `c.at(key)` | The state of a key |
| `c.set(key, value, time)`, `c.update(key, f)` | Puts or changes a value. A load that runs is ignored |
| `c.invalidate(key)`, `c.invalidate_if(f)` | Marks entries as old. A mounted load loads now |
| `c.recheck()` | Checks the age of the entry of each mounted load again |
| `c.remove(key)`, `c.remove_if(f)` | Removes entries |
| `c.cancel(key)` | The result of the running load is ignored |

A value that gets older while it is shown does not load again by itself. To refresh on focus on the web and DVUI, write `<boink:window event="focus" on={|_| users = users.recheck()} />`.

A key can be a number, `Str`, `Bool`, a tag, or a record or list of these. Do not use a float, and do not put a token in a key, because the key is printed in the page.

## Pages, components and the server

In a [routed app](/docs/boink/routing), keep the cache in a layout and declare the load in the page: `user = root.users.at(params.id).from(Api.get_user!)`. Start a save that must finish after the user leaves the page on `ctx.top()`.

A server render runs no task. A load with no value renders its pending part. To render a value on the server, `set` it in `init!`. Loads need [JSPI](/docs/boink/tasks) on the web. The repository has a complete app in `examples/loads`.
