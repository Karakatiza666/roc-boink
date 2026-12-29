---
description: "The boink:every element: run a handler at a fixed interval while a part of the page is mounted."
---

`<boink:every>` runs a handler again and again, at a fixed interval in milliseconds. Use it for a clock, a countdown or a regular check. It draws nothing.

The timer starts when the block of the element mounts and stops when the block is removed. So to pause it, put it in an `{#if}`.

```boink Ticker.boink
<script lang="roc">
import core.Ctx

Model : { running : Bool, seconds : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { running: Bool.False, seconds: 0 }
</script>

<main>
	<p>{seconds} s</p>
	<button onclick={|_| running = !running}>Start or stop</button>
	{#if running}
		<boink:every ms="1000" on={|_| seconds = seconds + 1} />
	{/if}
</main>
```

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `ms` | Static text, a whole number | The interval in milliseconds |
| `on` | `{\|now\| ...}` | The handler. `now` is the time in milliseconds since 1970, as a `Str` |

Both are required, and the element has no children.

`ms` is fixed text, not a hole, `{expr}`. To change the speed, write one element for each speed, each in its own branch.

<!-- with
Model : { fast : Bool, n : U64 }
-->

```boink
{#if fast}
	<boink:every ms="100" on={|_| n = n + 1} />
{:else}
	<boink:every ms="1000" on={|_| n = n + 1} />
{/if}
```

## Errors

A missing attribute, an `ms` that is not a whole number, or children give the error `SUBSCRIPTION`.

## Platforms

`<boink:every>` works on every platform. A server render and a static export do not run it. On a phone, a page below another page of the [stack](/docs/mobile/stack) stays mounted, so its timer continues to run.

Do not use it to move something on the screen. For that, use [transitions](/docs/boink/transition). The web, Blitz and DVUI also have [`<boink:frame>`](/docs/boink/boink-frame). For work that waits between steps, a loop in a [`<boink:effect>`](/docs/boink/boink-effect) can fit better.
