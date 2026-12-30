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

- A lazy `{#each}` must be the only child of a `list`, but for the `column` children of a table. In another place it is the error `LAZY PLACE`.
- A `list` scrolls by itself. Give it `opening-height`. Do not put it in a `scroll`, because it gets no height there.
- A row with the focus stays mounted while it is scrolled out of sight.
- `onrange` gets `start`, `end` (not included) and `len`.
- `keep_if` works, and the places count the items that it keeps.
- `ctx.scroll_to!(selector, target, align)` scrolls. The target is `Key(k)` or `Index(i)`, and the alignment is `Start`, `Center`, `End` or `Nearest`.

`lazy={{ initial: 100, overscan: 8 }}` sets how many rows exist before the layout is known (50 by default) and past each edge (4).

Without `lazy`, the app mounts a block for each item at the start, and the table makes the views of a row when it first shows the row. Use `lazy` from about a thousand rows.

## Tables with columns

A `list` with `column` children is a table with a header. The columns come first. The children of each `row` are its cells, one for each column in order. A row with fewer children has empty cells.

```boink Files.boink
<script lang="roc">
import macos.Mac

File : { name : Str, size : U64 }

Model : { files : List(File), sort : Mac.SortState }

by_size : List(File), Mac.SortState -> List(File)
by_size = |files, sort|
	match sort {
		Sorted({ column: 1, direction }) => {
			up = files.sort_with(|a, b| if (a.size < b.size) Before else if (a.size > b.size) After else Same)
			if (direction == Desc) up.rev() else up
		}
		_ => files
	}
</script>

<list aria-label="Files" sort={sort} onsort={|e| sort = Sorted(e)} autosave="files" opening-height={320}>
	<column title="Name" width={AtLeast(160)} sortable={Bool.False} />
	<column title="Size" width={Fixed(80)} text-align={Trailing} />
	{#each by_size(files, sort) as f (f.name) lazy}
		<row><text>{f.name}</text><text>{f.size} KB</text></row>
	{/each}
</list>
```

| Attribute | On | Values |
|---|---|---|
| `title` | `column` | The text of the header |
| `width` | `column` | `Fixed(n)`: the opening width. `AtLeast(n)`, `AtMost(n)`, `Between({ min, max })`, `Fill`: the column takes a share of the room that the fixed columns leave, within its limits |
| `text-align` | `column` | `Leading`, `Center` or `Trailing`: the header and where a narrow cell goes |
| `sortable` | `column` | `Bool`. A click on the header sends `sort` (true) |
| `resizable` | `column` | `Bool`. The user can drag the edge of the header (true) |
| `tooltip` | `column` | The hover tip of the header |
| `id` | `column` | The key of the column for `autosave`. The default is the title |
| `sort` | `list` | `Mac.SortState`: `NoSort`, or `Sorted({ column, direction })`. The header that shows the arrow |
| `onsort` | `list` | Gets an `Input.SortEvent`, `{ column, direction }`. `column` is the place of the column in the template, from 0. `direction` is `Asc`, or `Desc` after a second click on the sorted column |
| `autosave` | `list` | A name. The system keeps the widths and the order that the user gives the columns under this name. A spec run does not keep them |

The app sorts its rows. The arrow moves when the app sets `sort`. The user can drag a header to put its column in another place; `column` in `onsort` stays the place in the template.

## Selection

The app owns the selection of a `list`. The user selects rows, the list tells the app, and the app sets `selected` on its rows.

```boink Picks.boink
<script lang="roc">
import core.Lazy

File : { id : U64, name : Str }

Model : { files : List(File), picked : List(U64), opened : Str }
</script>

<list aria-label="Files" selection={Multiple} opening-height={320}
	onselectionchange={|places| picked = Lazy.pick(files, places).map(|f| f.id)}>
	{#each files as f (f.id) lazy}
		<row selected={picked.contains(f.id)} onactivate={|_| opened = f.name}><text>{f.name}</text></row>
	{/each}
</list>
```

| Attribute or event | On | Values |
|---|---|---|
| `selection` | `list` | `Mac.Selection`: `NoSelection`, `Single` (the default) or `Multiple`. With `Multiple`, a Shift click adds the rows from the last click, a Command click adds or removes one row, and Command-A selects all |
| `selected` | `row` | `Bool`. The row shows as selected. The host changes the table's selection only where `selected` differs from it. A row without `selected` keeps the selection that the user gave it |
| `onselectionchange` | `list` | Gets `Input.Places`: the places of all selected rows, from 0, in order. One event for each change by the user. A change by the app sends no event |
| `onactivate` | `row` | A double click on the row, or Return in the list: each selected row in order |
| `onselect` | `row` | The row that the user selected last. It stays for apps that select one row |

A place is the index of the row in the list of the `{#each}`, so `Lazy.pick(items, places)` gives the items. Use the list that the `{#each}` shows, for example the sorted list. In a lazy list a place can be a row that is not mounted: the user can select rows out of sight with Shift or Command-A. Such a row shows its `selected` when it mounts. A row that is not mounted gets no `activate`.

The spec step `(host select-rows "#ID" PLACE ...)` selects the places of the list `#ID` as the user does, places that are not mounted too. `(click ROW :mods "Shift")` and `(click ROW :mods "Primary")` are the Shift and Command clicks, `(dblclick ROW)` the double click.

## Drag reorder

`reorder` on a `list` lets the user drag rows to another place in the list. The app moves its items.

```boink Order.boink
<script lang="roc">
import core.Input

Model : { tasks : List(Str) }
</script>

<list aria-label="Tasks" selection={Multiple} reorder onreorder={|r| tasks = Input.apply_reorder(tasks, r)} opening-height={240}>
	{#each tasks as t (t)}
		<row><text>{t}</text></row>
	{/each}
</list>
```

| Attribute or event | On | Values |
|---|---|---|
| `reorder` | `list` | No value. The user can drag rows of this list |
| `onreorder` | `list` | Gets an `Input.Reorder`, `{ from, to }`: the places dragged, and the place before which they go, both in the list before the move |

A drag that begins on a selected row takes all selected rows. `Input.apply_reorder(items, r)` moves them and keeps their order. Use the list that the `{#each}` shows. If the app sorts the rows, keep the shown order and remove the sort, as `examples/macos/table` does. A row cannot go to another list.

The spec step `(host drag-row "#ID" PLACE GAP)` drags the row at `PLACE` of the list `#ID` and drops it before the row at `GAP`. The row at `PLACE` must be mounted.

To practice this in a small app, do the lesson [Lists](/tutorial/macos/lists).
