# 7. Each

To show a list, use `{#each}`.

```html
<ul>
	{#each todos as todo (todo.id)}
		<li>
			{todo.text}
			<button onclick={|_| drop(todo)}>x</button>
		</li>
	{:else}
		<li>Nothing to do.</li>
	{/each}
</ul>
```

`{#each todos as todo (todo.id)}` repeats its body for each item of the list `todos`, and names the current item `todo`.

The part in parentheses is the **key**, which identifies an item. When the list changes, Boink uses the keys to find which rows stayed, which are new and which were removed, and updates only what changed. Give every item a key that does not change, such as an id. Do not use the position.

The `{:else}` part is shown when the list is empty.

Inside an item you may read and write its fields: `todo.text = "..."` works in a handler. `drop(todo)` removes the item from its list.

The Add button builds a new item and appends it with `todos.append(...)`. It writes `next` too, so the next item gets a new id.

There are more ways to change a list in place: [Templates, 2. List edits](../../templates/02-list-edits).

## Try it

- Add a button to each row that writes `todo.text = "${todo.text}!"`.
- Make a button that reverses the list: `todos = todos.rev()`.

Next: [8. Derived values](../08-derived)
