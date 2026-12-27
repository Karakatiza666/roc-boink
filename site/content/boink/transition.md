---
description: "Animate an element as it comes and goes with transition:, with the kinds, options and modifiers of all animations."
---

`transition:kind` plays when an element comes, and plays backwards when it goes. The element stays on the page until the animation ends.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False }
</script>

<main>
	<button onclick={|_| open = !open}>Details</button>
	{#if open}
		<p transition:fade>This fades in and out.</p>
		<p transition:slide={{ duration: 600 }}>This slides open and shut.</p>
	{/if}
</main>
```

"Comes and goes" means the block around the element: `{#if}`, `{#each}`, `{#match}`, `{#key}`. Nothing plays when the page first shows. Close and open again quickly, and the animation turns back from where it is.

This page has the options that `transition:`, [`in:` and `out:`](/docs/boink/in-out) share.

## Kinds and options

Options are a record, `transition:fly={{ y: 20 }}`. Each has a default.

| Kind | Options (default) |
|---|---|
| `fade` | `duration` (400 ms), `delay` (0), `easing` (`"linear"`) |
| `fly` | `x`, `y` (0 px), `opacity` (0), and `duration`, `delay`, `easing` |
| `slide` | `axis` (`Y` or `X`), and the same three |
| `scale` | `start` (0), `opacity` (0), and the same three |
| `blur` | `amount` (5 px), `opacity` (0), and the same three |

`opacity` and `start` are the values at the hidden end. `easing` is a CSS easing as a string. `fade` is linear by default, and `fly`, `slide` and `scale` slow down toward the end.

The options must be constants: a literal or a name of the script. A field of the model is the error `DIRECTIVE`.

## Modifiers

| Modifier | Effect |
|---|---|
| `\|local` | The default: play only when the element's own block comes or goes |
| `\|global` | Play also when an outer block comes or goes |
| `\|always` | Play also when the user asks for reduced motion |

With reduced motion, the built-in kinds are instant unless they have `\|always`.

## A kind of your own

A kind is a Roc function of the script that gives an `Anim`. Build one from two states with `Anim.between`, from several with `Anim.keyframes`, or from a function of the progress with `Anim.custom`.

```boink Pop.boink
<script lang="roc">
import core.Ctx
import html.Anim

Model : { open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False }

pop : {} -> Anim
pop = |{}| Anim.keyframes({ duration: 300, frames: [(0, "transform: scale(0)"), (0.6, "transform: scale(1.1)"), (1, "transform: scale(1)")] })
</script>

<main>
	<button onclick={|_| open = !open}>Pop</button>
	{#if open}<p transition:pop>Hello</p>{/if}
</main>
```

## With CSS classes

`transition:css` leaves the motion to your stylesheet. Boink sets `data-closed`, `data-enter`, `data-leave` and `data-transition` on the element at the right times, so Tailwind classes such as `transition data-closed:opacity-0` work.

## Errors

A kind that does not exist is an error of Roc, such as `html.Anim.wobble does not exist`. An unknown option is a type mismatch. An unknown modifier is `MODIFIER`.

## Other platforms

The words are the same. The kinds come from the platform's own type, and easings are tags there, such as `OutCubic`, not strings.

| Platform | What differs |
|---|---|
| Blitz | As the web |
| [DVUI](/docs/dvui/styling) | `fade`, `fly`, `slide`, `custom`. No `scale`, `blur` or `css` |
| [macOS](/docs/macos/animation) | No `blur` or `css`; springs, and kinds for table rows |
| [Phones](/docs/mobile/animation) | No `slide`, `blur` or `css`; springs, `stagger` and `per_os` |
