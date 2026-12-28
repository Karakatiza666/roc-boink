---
description: "Show a pending part while a task runs, then the result or the error, with {#await}."
---

`{#await}` runs a task and shows one part while it runs, and another when it ends.

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.Io

Model : { n : U64 }

square! : U64, Io({}) => Try(U64, [Canceled, TooBig])
square! = |n, io| {
	io.sleep!(800)?
	if n > 8 { Err(TooBig) } else { Ok(n * n) }
}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 3 }
</script>

<main>
	<button onclick={|_| n = n + 1}>n = {n}</button>

	{#await |io| square!(n, io)}
		<p>Thinking</p>
	{:then answer}
		<p>{n} squared is {answer}.</p>
	{:catch err}
		<p role="alert">{Str.inspect(err)}</p>
	{/await}
</main>
```

Press the button. The running task is canceled, and a new one starts.

## The parts

| Part | |
|---|---|
| `{#await task}` | The task, `\|io\| ...`. The pending part follows it |
| `{:then value}` | Shows for `Ok(value)` |
| `{:catch err}` | Shows for any `Err` but `Canceled`. The name may be left out |
| `{/await}` | Ends the block |

Each part may be empty or left out. Without a pending part, write `{#await task then value}...{/await}`.

The task's error type has `Canceled` in it. A task reads the model when it starts, and cannot write it. For work that writes the model, see [tasks](/docs/boink/tasks).

## When it starts again

The task starts again when a field of the model that it reads changes. The old task is canceled, and the pending part shows again. A block that is removed, or a removed list item, cancels its task too.

Two options go after the task (after `then value` in the short form):

| Option | Meaning |
|---|---|
| `key={text}` | Start again when this `Str` changes, instead of the fields the task reads |
| `delay={ms}` | Do not show the pending part at once |

For a retry button, give the task a counter to read, and add to it in `{:catch}`. Or put the counter in the key: `key={"${id}/${retry.to_str()}"}`.

With `delay`, the block keeps what it showed for the first `ms` milliseconds: nothing the first time, the old result later. A task that ends in that time shows its result with no flash of the pending part. A pending part that does appear stays for at least `ms`. The value is a whole number or an expression of the model.

## Rules

- A list over the value, `{#each hits as h (h.id)}` under `{:then hits}`, is read-only. A write to an item, `bind:` or a `ctx` handler in it is the error `AWAIT EACH`.
- A value name must not be the name of a field. Such a name is the error `NAME CLASH`.
- The error `AWAIT` covers the form: no task, `{:else}`, a part twice, or a bad `delay`.

A server render and a static export show the pending part. On the web, a task that waits needs a browser with JSPI. See [what the browser needs](/docs/web/getting-started#what-the-browser-needs).

`{#await}` also takes a [load](/docs/boink/loads), a value that is cached and shared. The block works on the web, Blitz, DVUI, macOS and phones.
