# 1. Transitions

A transition lets an element fade or slide when an `{#if}` mounts or removes it, so the eye can follow what changed. Without a transition, the element appears and disappears at once.

```html
	<button onclick={|_| open = !open}>Details</button>

	{#if open}
		<p transition:fade>This one fades both ways.</p>
		<p transition:slide={{ duration: 800 }}>This one slides open and shut.</p>
		<p in:fly={{ x: -200 }} out:scale={{ duration: 800 }}>This one flies in and shrinks away.</p>
	{/if}
```

There are three words to put on an element:

- `in:` plays when the element is mounted.
- `out:` plays when the element is removed. The element stays on screen until the play ends, and only then does Boink remove it.
- `transition:` does both with one kind.

The part after the colon is the kind: `fade`, `fly`, `slide`, `scale` and `blur` are built in. Options go in double braces. `duration` and `delay` are in milliseconds, and the default duration is 400. `fly` takes `x` and `y`, the distance in pixels that it starts from. The options are constants, so they cannot read the model.

Most kinds change only how the element is drawn. The element keeps its space until it is removed, and then the line below jumps up. `slide` animates the size, so the content after it moves smoothly while it plays.

Some people ask their system for less motion. For them, no play runs, so elements appear and disappear at once. Add `|always` to a word, as in `transition:fade|always`, for a play that must run anyway.

The full list of kinds and options is in the [GUIDE, Animation](../../../docs/GUIDE.md#animation). It is written for phone apps, where some rules differ.

## Try it

- Click the button twice quickly. The first paragraph reverses from the opacity that it has reached.
- Turn on "reduce motion" in your system settings (or emulate `prefers-reduced-motion` in the browser's developer tools), then click. Now write `transition:fade|always` and click again.
- Add `<p transition:fly={{ y: 40 }}>Extra.</p>` inside the `{#if}`.

Next: [2. Lists](../02-lists)
