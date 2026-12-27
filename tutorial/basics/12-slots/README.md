# 12. Slots

A prop passes a value, and a **slot** passes markup.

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

The page uses the card like this:

```html
<Card title="Counter" bind:open={a.open}>
	<button onclick={|_| n = n + 1}>Clicked {n}</button>
	{#snippet footer()}<b>{n} so far</b>{/snippet}
</Card>
```

Whatever you put between `<Card>` and `</Card>` is the slot `children`. The card shows this slot at `{@render children()}`.

The content of a slot with a name, such as `footer`, comes from a `{#snippet footer()}` between the tags. The card renders it with `{#render footer()}`. The part after `{:else}` is the fallback, which is shown when the page gives no `footer`. A slot that the component always needs, such as `children` here, is written `{@render name()}`.

The content belongs to the page that contains it, so the button reads the page's `n`, although the card shows the button.

A snippet can also take arguments, and you can use it inside one file: [Templates, 4. Snippets](../../templates/04-snippets).

## Try it

- Delete the `footer` snippet from the first card. The fallback appears.
- Give the card a `header` slot, with a fallback of `{title}`.

Next: [13. Await](../13-await)
