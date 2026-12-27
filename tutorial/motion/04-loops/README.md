# 4. Loops

This lesson shows how to make an animation that repeats, such as a "Loading" text that pulses. Such a loop does not depend on the model, because it repeats while the element is mounted. In a browser, write it in CSS.

```html
	<style>
		@keyframes pulse { 50% { opacity: 0.2; } }
		.loading { animation: pulse 1s infinite; }

		@media (prefers-reduced-motion: reduce) {
			.loading { animation: none; }
		}
	</style>

	<button onclick={|_| busy = !busy}>Toggle</button>

	{#if busy}
		<p class="loading" out:fade>Loading...</p>
	{:else}
		<p in:fade>Ready.</p>
	{/if}
```

`@keyframes` names the steps of one pass, and `animation: pulse 1s infinite` runs a pass of one second again and again. The loop starts when the element appears and ends when it is removed. Boink runs no code for it.

You must stop a CSS loop yourself for people who ask for less motion. The `@media` block does that. The `in:` and `out:` plays stop by themselves.

The loop does not delay the exit. `out:fade` plays once, then the paragraph is removed.

DVUI, macOS and phone apps have no CSS loops. There you write a loop on the element with the word `play:`, as in `play:fade|forever|alternate`. In a web or Blitz app, `play:` is a compile error that tells you to use CSS. See the [GUIDE, A loop on the web is CSS](../../../docs/GUIDE.md#a-loop-on-the-web-is-css).

## Try it

- Make the pulse slower: `3s`.
- Add `play:fade` to the `Ready.` paragraph and run `boink check app.roc` to read the error.

Next: [5. Time line](../05-timeline)
