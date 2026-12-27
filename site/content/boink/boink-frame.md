---
description: "The boink:frame element: run a handler on each frame, to drive motion that the model holds."
---

`<boink:frame>` runs a handler once on each frame of the screen. Use it when the model holds the motion: a number that counts up, a chart that draws itself, a slider that scrubs.

For an element that fades or moves when it comes or goes, you do not need it: see [`transition:`](/docs/boink/transition).

## With a time line

`core.Timeline` is a play head in the model. Step it on each frame, and mount the element only while it moves.

```boink Bar.boink
<script lang="roc">
import core.Ctx
import core.Timeline

Model : { show : Timeline }

bar : Timeline -> Str
bar = |t| "height: 20px; background: #46c; width: ${t.eased(CubicOut, [(0, 0.0), (1, 100.0)]).to_str()}%"

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { show: Timeline.new({ duration: 600 }) }
</script>

<main>
	{#if show.moving()}<boink:frame on={|t| show = show.step(t)} />{/if}
	<div style={bar(show)}></div>
	<button onclick={|_| show = show.play()}>Play</button>
	<button onclick={|_| show = show.reverse()}>Back</button>
</main>
```

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `on` | `{\|t\| ...}` | The handler. `t` is the time of the frame in milliseconds, an `F64` |

`on` is the only attribute, and the element has no children. Use the difference between two values of `t`, not the value itself: where the clock starts depends on the platform.

## When it runs

It runs on each frame while its block is mounted. No more frames are asked for after the block goes, also when the handler itself closes the `{#if}`.

> [!NOTE]
> Keep the element inside an `{#if}` that is false when nothing moves. Without it the handler runs on every frame for as long as the page is open.

Reduced motion is your choice here: the handler runs all the same. Read the setting with [`<boink:media>`](/docs/boink/boink-media), and jump to the end when the user asks for less motion.

## Platforms

| Platform | `<boink:frame>` |
|---|---|
| Web, Blitz, DVUI | Yes |
| macOS, Android, iOS | No: the element is the error `SUBSCRIPTION` |

On Android and iOS, use `pose` for a state that moves: see [Animation](/docs/mobile/animation). A server render and a static export run no frames.
