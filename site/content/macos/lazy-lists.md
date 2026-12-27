---
description: "On macOS, show long lists with a lazy {#each} in a list, which is a table that makes views only for the rows in sight."
---

A `list` is a native table, and each child of it is a `row`. With `lazy` on its [`{#each}`](/docs/boink/each), the table has a place for each item, and only the rows in sight have views.

```boink Contacts.boink
<script lang="roc">
import core.Lazy

Contact : { id : U64, name : Str }

Model : { contacts : List(Contact), sel : U64, shown : Lazy.Shown }

contact : U64 -> Contact
contact = |i| { id: i + 1, name: "Contact ${(i + 1).to_str()}" }

init! = |_args, _ctx| {
	contacts: (0.U64..<10000).iter().map(contact).collect(),
	sel: 0,
	shown: { start: 0, end: 0, len: 0, pinned: Err(None) },
}
</script>

<vstack spacing={8} padding={All(16)} align={Fill} width={AtLeast(360)}>
	<text>From row {shown.start + 1} of {shown.len}</text>
	<button onclick={|_, ctx| ctx.scroll_to!("#contacts", Index(500), Start)}>Go to row 501</button>
	<list id="contacts" opening-height={320} width={Fill} height={Fill}>
		{#each contacts as c (c.id) lazy onrange={|r| shown = r}}
			<row spacing={6} onselect={|_| sel = c.id}>
				<text weight={if c.id == sel Bold else Regular}>{c.name}</text>
			</row>
		{/each}
	</list>
</vstack>
```

## The rules on macOS

- A lazy `{#each}` must be the only child of a `list`. In another place it is the error `LAZY PLACE`.
- A `list` scrolls by itself. Give it `opening-height`. Do not put it in a `scroll`, because it gets no height there.
- A row with the focus stays mounted while it is scrolled out of sight.
- `onrange` gets `start`, `end` (not included) and `len`.
- `keep_if` works, and the places count the items that it keeps.
- `ctx.scroll_to!(selector, target, align)` scrolls. The target is `Key(k)` or `Index(i)`, and the alignment is `Start`, `Center`, `End` or `Nearest`.

`lazy={{ initial: 100, overscan: 8 }}` sets how many rows exist before the layout is known (50 by default) and past each edge (4).

Without `lazy`, the app mounts a block for each item at the start, and the table makes the views of a row when it first shows the row. Use `lazy` from about a thousand rows.

To practice this in a small app, do the lesson [Lists](/tutorial/macos/lists).
