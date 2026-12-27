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

Nothing here mentions the desktop. `bind:value`, `{#each}` and `<style>` work as they do in a browser. To run the same page on the web, point the platform line of `app.roc` at `platforms/web/main.roc`.

Blitz keeps the nesting of your markup and lays it out with CSS, so familiar rules apply: flexbox, margins, fonts and colors. Some features of a browser are not available, and [the next lesson](../03-from-the-web) lists them.

Run the app with `boink dev app.roc` in the lesson directory.

## Try it

- Add an `<h2>` with a CSS rule for its color.
- Add two notes, then give `ul` the rule `display: flex; gap: 8px`.

Next: [3. What does not carry over](../03-from-the-web)
