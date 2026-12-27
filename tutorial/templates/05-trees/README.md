# 5. Trees

This lesson draws a tree with a snippet that renders itself. Directories contain directories, and you do not know how deep they go. A snippet can render itself, and each level can have its own buttons.

`Tree.roc` defines a small tree type. Each node has a name, an `open` flag, a number of likes and its children. It is in a `.roc` file, next to `app.roc`.

```roc
Tree := { id : U64, name : Str, open : Bool, likes : U64, kids : List(Tree) }.{
	is_eq : _
```

`Page.boink` draws it:

```html
{#snippet node(n : Tree)}
	<li>
		<button onclick={|_| n.open = !n.open}>{n.name}</button>
		<button onclick={|_| n.likes = n.likes + 1}>likes: {n.likes}</button>
		{#if n.open}
			<ul>
				{#each n.kids as k (k.id)}
					{@render node(k)}
				{/each}
			</ul>
		{/if}
	</li>
{/snippet}

<main>
	<ul>{@render node(tree)}</ul>
</main>
```

The snippet calls itself inside `{#each}`, once for each child. `n` is the node of the level, so `n.open = !n.open` changes exactly the node whose button you clicked, at any depth. No code has to search the tree for it.

A snippet that renders itself needs a type on every parameter. Its next level must be in one `{#each}` over a list of the node, and the tree stops at 64 levels. The rules and the other forms are in [GUIDE.md](../../../docs/GUIDE.md#a-tree-that-changes).

## Try it

- Click the "likes" button of `Page.boink`, then close `src` and open it again. The likes are still there, because they are in the model.
- Add a button: `<button onclick={|_| n.kids = n.kids.append(Tree.leaf(n.id * 10 + n.kids.len(), "new"))}>add</button>`.
- Remove the `: Tree` from the snippet and read the error.

Next: [6. Lazy lists](../06-lazy-lists)
