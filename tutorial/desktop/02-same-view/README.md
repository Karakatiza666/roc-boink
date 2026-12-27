# 2. The same view

You write a desktop page exactly like a web page. This one has an input, a list and some CSS:

```html
<main>
	<h1>Notes</h1>
	<input placeholder="A note" bind:value={draft} />
	<button onclick={|_| if !draft.is_empty() { notes = notes.append(draft); draft = "" }}>Add</button>
	<ul>
		{#each notes as note (note)}
			<li>{note}</li>
		{:else}
			<li><i>Nothing yet.</i></li>
		{/each}
	</ul>
	<style>
		main { font-family: sans-serif; margin: 16px; }
		li { margin: 4px 0; }
	</style>
</main>
```

Nothing here mentions the desktop. `bind:value`, `{#each}` and `<style>` work as they do in a browser, and the same file runs on the web platform. To do that, change the platform line of `app.roc` back.

Blitz keeps your markup as you write it and lays it out with CSS, so familiar rules apply: flexbox, margins, fonts, colors.

A few browser features are not available. Date and color pickers, `contenteditable` and `popover` show nothing, so use plain inputs or controls of your own.

Run it with `boink dev --host=blitz app.roc`.

## Try it

- Add a `<h2>` with a CSS rule for its color.
- Give the list `display: flex; gap: 8px`.

Next: [3. Dialogs](../03-dialogs)
