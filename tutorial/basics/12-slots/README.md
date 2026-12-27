# 12. Slots

A prop passes a value. A **slot** passes markup.

`Card.boink`:

```html
<section>
	<h2 onclick={|_| open = !open}>{title}</h2>
	{#if open}
		<div>{@render children()}</div>
	{/if}
	<footer>
		{#render footer()}{:else}<i>No footer</i>{/render}
	</footer>
</section>
```

The page that uses it:

```html
<Card title="Counter" bind:open={a.open}>
	<button onclick={|_| n = n + 1}>Clicked {n}</button>
	{#snippet footer()}<b>{n} so far</b>{/snippet}
</Card>
```

Whatever you put between `<Card>` and `</Card>` is the slot `children`. The card shows it where it says `{@render children()}`.

A slot with a name, like `footer`, comes from a `{#snippet footer()}` in the use. The card asks for it with `{#render footer()}`, and what follows `{:else}` is the fallback for when the use gives none. A slot that the component needs always, like `children` here, is written `{@render name()}`.

The content belongs to the page that wrote it, so the button reads the page's `n`, even though the card draws it.

A snippet can also take arguments, and it can be used inside one file: [Templates, 4. Snippets](../../templates/04-snippets).

## Try it

- Delete the `footer` snippet from the first card. The fallback appears.
- Give the card a `header` slot, with a fallback of `{title}`.

Next: [13. Await](../13-await)
