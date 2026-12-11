# 6. If

Parts of a page can come and go. `{#if}` shows its content only while a condition holds.

```html
{#if temp < 10}
	<p>Wear a coat.</p>
{:else if temp < 25}
	<p>Nice weather.</p>
{:else}
	<p>Find some shade.</p>
{/if}
```

The condition is any Roc `Bool`. The `{:else if}` and `{:else}` parts are optional.

Only one branch exists in the page at a time. When the temperature crosses 10, Boink removes the coat paragraph and puts the next one in its place. The branches you do not see cost nothing.

Blocks like this start with `{#`, continue with `{:` and end with `{/`. You will meet a few more of them.

## Try it

- Add a branch for freezing weather, below 0.
- Wrap a single `<p>` in `{#if temp > 30}...{/if}` with no `else`.

Next: [7. Each](../07-each)
