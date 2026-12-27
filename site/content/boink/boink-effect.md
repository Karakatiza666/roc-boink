---
description: "The boink:effect element: start a task or run commands while a part of the page is mounted, and again when a value changes."
---

`<boink:effect>` keeps something outside the model synchronized with the model: a request, a loop, a socket, the focus. It draws nothing. It exists as long as the block around it, which is the page, an `{#if}` branch or one row of an `{#each}`.

It has two forms. `run` starts a [task](/docs/boink/tasks), which can wait and write the model. `do` runs commands that end at once.

```boink Clock.boink
<script lang="roc">
import core.Ctx
import core.Io
import core.Writer

Model : { open : Bool, seconds : U64 }

clock! : Io({}), Writer(U64) => Try({}, [Canceled])
clock! = |io, w| {
	io.sleep!(1000)?
	w.write!(|n| n + 1)
	clock!(io, w)
}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.True, seconds: 0 }
</script>

<main>
	<button onclick={|_| open = !open}>Start or stop</button>
	<p>{seconds} s</p>
	{#if open}
		<boink:effect at={seconds} run={clock!} />
	{/if}
</main>
```

When the `{#if}` closes, the task is canceled.

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `run` | A lambda or the name of a script function | The task. It starts when the block mounts |
| `do` | `{\|ctx\| ...}` | Commands. They run when the block mounts |
| `at` | Paths, such as `{hits}` or `{hits, busy}` | The only places the task can write. With `run` only |
| `key` | A `Str` expression | Replaces the key that boink derives |
| `name` | Text | The name of the task in traces |

An effect has `run` or `do`, not both, and no children.

## When it runs again

boink makes a **key** from the values that `run` or `do` reads. When the key changes, `do` runs again, and a task is canceled and a new one starts. A function that reads nothing, such as `clock!` above, starts once for each mount. With `key={""}`, an effect also starts once for each mount.

## The writers of a task

With one path in `at`, the task has the type `Io({}), Writer(T) => Try(...)`. With several, the second argument is a record with a writer for each. With no `at`, the task gets only `Io({})` and writes nothing.

To read a value without starting the task again when it changes, put its path in `at` and read it with the writer's `read!`.

## Commands

`do` takes a function of the `Ctx`:

```boink
<script lang="roc">
import core.Ctx

Model : { theme : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { theme: "light" }
</script>

<main>
	<input bind:value={theme} />
	<boink:effect do={|ctx| ctx.log!(theme)} />
</main>
```

This effect logs at the mount and after each change of `theme`. A `do` cannot write the model or start a task.

## Errors

| Error | Cause |
|---|---|
| `EFFECT FORM` | Both or none of `run` and `do`, `at` with `do`, children, or an effect in the body of a recursive part |
| `EFFECT DO` | A write or a task in `do` |
| `EFFECT CYCLE` | The task writes a value that starts it again |
| `EFFECT KEY` | The code reads all of `model`, or a value of an opaque type with no `to_inspect` |

## Platforms

Every platform runs effects. On the web, `run` needs a browser with [JSPI](/docs/boink/tasks), as every task does. `do` does not need JSPI. A server render and a static export run no effect.

Often something else fits better: a function for a derived value, a handler for an answer to a click, [`{#await}`](/docs/boink/await) or a [load](/docs/boink/loads) for data. See [Effects and lifetime](/docs/boink/effects).
