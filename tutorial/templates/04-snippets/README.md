# 4. Snippets

A snippet is a named piece of markup inside a page, which you can show more than once. Here, two teams need the same scoreboard line. A component would also work, but it needs a file.

```html
{#snippet team(name : Str, score : I64)}
	<p>
		{name}: <b>{score}</b>
		<button onclick={|_| score = score + 1}>+1</button>
		<button onclick={|_| score = 0}>reset</button>
	</p>
{/snippet}
```

`{@render}` shows it, as often as you like:

```html
<main>
	{@render team("Red", red)}
	{@render team("Blue", blue)}
	<p>Together: {red + blue}</p>
</main>
```

The parameters have types, so a wrong argument is an error at the `{@render}`.

`score` is another name for what you pass. You passed the field `red`, so `score = score + 1` changes `red`, and "Together" updates too. You can also pass a value that is not a field, such as `"Red"`, but the snippet cannot write to it.

Use a snippet for a repeated piece of one page. Use a component when other files need it, or when it needs a file of its own. See [GUIDE.md](../../../docs/GUIDE.md#snippets-typed-parameters-and-recursive-snippets) for more.

## Try it

- Write `{@render team(blue, blue)}` and run `boink check app.roc`. The error names the parameter and its type.
- Write `{@render team("Sum", red + blue)}`. A sum is not a field, so the buttons have nothing to write, and the check reports it.

Next: [5. Trees](../05-trees)
