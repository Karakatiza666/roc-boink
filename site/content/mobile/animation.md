---
description: "Animate a phone app: enter and exit, moves in a list, pose, springs, loops and one animation for each OS."
---

An animation runs on the phone. Your app only marks an element, and Roc is not called for each frame. A play only draws: it never changes the size of an element.

| Word | When it plays |
|---|---|
| `in:kind` | The element comes |
| `out:kind` | The element goes |
| `transition:kind` | Both, and it can turn back |
| `animate:flip` | An item of a keyed `{#each}` moves |
| `play:kind` | While the element is there |
| `pose={...}` | The drawn state changes |

```boink Saved.boink
<script lang="roc">
import core.Ctx

Model : { note : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { note: Bool.False }
</script>

<column spacing={8} padding={All(16)}>
	<button onclick={|_| note = !note}>Save</button>
	{#if note}
		<text in:fly={{ y: 20 }} out:scale={{ start: 0.5, duration: 300 }}>Saved</text>
	{/if}
</column>
```

The words themselves are in [`transition:`](/docs/boink/transition) and [`animate:`](/docs/boink/animate). The kinds of a phone are its own.

## Kinds

| Kind | Options (default) |
|---|---|
| `fade` | `duration` (400), `delay` (0), `easing` (`Linear`) |
| `fly` | `x`, `y` (0), `opacity` (0), `duration`, `delay`, `timing` (`Curve(OutCubic)`) |
| `scale` | `start` (0), `opacity` (0), `duration`, `delay`, `timing` |
| `custom` | `frame`, a function of the progress (required), `duration`, `delay`, `easing` |
| `per_os` | `android` and `ios`, each a `MobileAnim` |

`slide` is an error on a phone, because it changes the layout. Use `fly` or `scale`. `fly`, `scale` and `pose` take `timing: Spring({ mass, stiffness, damping })` in place of a curve.

## A pose

`pose` is the drawn state of an element: `opacity`, `dx`, `dy`, `sx`, `sy`, `rotate`. When a number changes, the phone plays from the old value to the new one. `pose` is only on phones.

## Loops

```boink Recording.boink
<script lang="roc">
import core.Ctx

Model : { recording : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { recording: Bool.True }
</script>

<column>
	{#if recording}
		<text play:fade|forever|alternate={{ duration: 800 }}>Recording</text>
	{/if}
</column>
```

A loop draws each frame while it is there, so remove the element when the work is done.

## A move in a list

`animate:flip` goes on the root element of an item of a keyed `{#each}`, in a `<column>`, a `<row>` or a `<form>`. It is not for the rows of a `<list>`.

## One animation for each OS

A function in the script can return `MobileAnim.per_os({ android, ios })`: the phone plays the part of its OS. `.stagger(60)` on a spec delays each item more than the one before.

## Reduced motion

When the user asks for reduced motion, no play runs: an enter shows its end state and an exit ends at once. A play with `|always` runs anyway. Use it only when the motion carries meaning.

While an exit plays, the element is still on screen, but it takes no touch, has no focus and is hidden from screen readers.
