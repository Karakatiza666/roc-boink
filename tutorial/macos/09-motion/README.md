# 9. Motion

A block that appears can move into its place. Core Animation plays the motion, so your app does no work for each frame.

```html
<vstack spacing={8} padding={All(20)} align={Fill} width={AtLeast(320)}>
	<button onclick={|_| open = !open}>Details</button>
	{#if open}
		<box transition:disclose fill={ControlBackground} radius={8} padding={All(12)}>
			<text>Three kinds of fruit</text>
		</box>
	{/if}
	<button onclick={|_| fruits = fruits.rev()}>Reverse</button>
	{#each fruits as fruit (fruit)}
		<text animate:flip={{ duration: 300 }}>{fruit}</text>
	{/each}
</vstack>
```

`transition:disclose` opens the place of the box when the block is mounted, and closes it when the block is removed. The elements below move with it. It works on a direct child of a `<vstack>` or `<hstack>`.

`animate:flip` slides the items of a keyed `{#each}` to their new places. `duration` is in milliseconds.

The directives are those of the web: `transition:`, `in:`, `out:` and `animate:`. See the [Motion lessons](../../motion/01-transitions). The kinds differ, and [Animation on macOS](../../../site/content/macos/animation.md) lists them. A kind that macOS lacks, such as `blur`, is a compile error.

`animate:flip` does not work on the rows of a `<list>`, because the table moves its rows itself.

When the user turns on "Reduce motion" in System Settings, these animations do not play.

## Try it

- Write `transition:fly={{ y: 20 }}` instead of `transition:disclose`.
- Change the `duration` to `2000` and click "Reverse".

Next: [10. Work in the background](../10-workers)
