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
- In a window with more content than it shows, a list can shrink to nothing. Give it a least height, such as `height={FillAtLeast(200)}`.
- A row with the focus stays mounted while it is scrolled out of sight.
- `onrange` gets `start`, `end` (not included) and `len`.
- `keep_if` works, and the places count the items that it keeps.
- `ctx.scroll_to!(selector, target, align)` scrolls. The target is `Key(k)` or `Index(i)`, and the alignment is `Start`, `Center`, `End` or `Nearest`.

`lazy={{ initial: 100, overscan: 8 }}` sets how many rows exist before the layout is known (50 by default) and past each edge (4).

Without `lazy`, the app mounts a block for each item at the start, and the table makes the views of a row when it first shows the row. Use `lazy` from about a thousand rows.

## Paged lists

When the list is too long for the model (a million rows on a server), the app holds one page and the list still has a place for each row. `count` is the number of places, `offset` the place of the first item of the page, and `placeholder` the item of a row whose page is not loaded:

<!-- with macos
import core.Http
import core.Io
import core.Loaded

Person : { id : U64, name : Str }

Model : { first : U64, people : Loaded(U64, List(Person), Http.Error) }

nobody : Person
nobody = { id: 0, name: "Loading" }

get_page! : U64, Io({}) => Try(List(Person), Http.Error)
get_page! = |n, io| Http.get("/api/people?page=${n.to_str()}").send!(io, Http.as_json({}))

held : Loaded(U64, List(Person), Http.Error), U64 -> List(Person)
held = |cache, at| cache.at(at // 100).ready() ?? []

page = people.at(first // 100).from(get_page!)
-->

```boink People.boink
{@load page}
<list id="people" opening-height={320}>
	{#each held(people, first) as p (p.id) lazy={{ count: 1_000_000, offset: first // 100 * 100, placeholder: nobody }} onrange={|r| first = r.start}}
		<row><text>{p.name}</text></row>
	{/each}
</list>
```

| Part | On macOS |
|---|---|
| The table | It has `count` rows. A row out of sight is an empty placeholder, as for any lazy list. A row in sight whose page is not loaded shows `placeholder` |
| The load | `page = people.at(first // 100).from(load_people!)` in the script, on a `Loaded` cache. `onrange` writes `first`, and the load of the new page starts |
| The selection | Places of `[0, count)`. `Lazy.pick_paged(list, offset, places)` gives the loaded items |

The full example is `examples/macos/table` (the People button) with the spec `specs/paged.scm`.

## Tables with columns

A `list` with `column` children is a table with a header. The columns come first. The children of each `row` are its cells, one for each column in order. A row with fewer children has empty cells.

```boink Files.boink
<script lang="roc">
import core.Ctx
import macos.Mac

File : { name : Str, size : U64 }

Model : { files : List(File), sort : Mac.SortState }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { files: [{ name: "a.txt", size: 4 }, { name: "b.png", size: 120 }], sort: NoSort }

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
import core.Ctx
import core.Lazy

File : { id : U64, name : Str }

Model : { files : List(File), picked : List(U64), opened : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { files: [{ id: 1, name: "a.txt" }, { id: 2, name: "b.txt" }], picked: [], opened: "" }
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
import core.Ctx
import core.Input

Model : { tasks : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tasks: ["Write", "Test", "Ship"] }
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

## Outline

An `outline` shows a tree. The app gives the rows in sight, in pre-order, each with its depth. The app owns which rows are open.

```boink Folders.boink
<script lang="roc">
import core.Ctx

Folder : { id : U64, name : Str, depth : U32, branch : Bool }

Model : { folders : List(Folder), open : List(U64) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	folders: [
		{ id: 1, name: "Documents", depth: 0, branch: Bool.True },
		{ id: 2, name: "Letters", depth: 1, branch: Bool.False },
		{ id: 3, name: "Music", depth: 0, branch: Bool.False },
	],
	open: [],
}

# The folders in sight, from all folders in pre-order: a folder shows when each folder above
# it is open. `hide` is the depth of the last closed folder.
visible : List(Folder), List(U64) -> List(Folder)
visible = |folders, open| {
	start : { shown : List(Folder), hide : U32 }
	start = { shown: [], hide: 1000 }
	folders.fold(start, |acc, f| {
		if (f.depth > acc.hide) {
			acc
		} else {
			hide = if (f.branch and !(open.contains(f.id))) f.depth else 1000
			{ shown: acc.shown.append(f), hide: hide }
		}
	}).shown
}
</script>

<outline aria-label="Folders" opening-height={240}>
	{#each visible(folders, open) as f (f.id)}
		<row depth={f.depth} branch={f.branch} open={open.contains(f.id)}
			ontoggle={|o| open = if (o) open.append(f.id) else open.drop_if(|x| x == f.id)}>
			<text>{f.name}</text>
		</row>
	{/each}
</outline>
```

| Attribute or event | On | Values |
|---|---|---|
| `depth` | `row` | `U32`, 0 at the top. A row is the child of the last row before it with one depth less. A row is at most one deeper than the row before it |
| `branch` | `row` | `Bool`. The row shows a disclosure triangle |
| `open` | `row` | `Bool`. The branch is open. The rows after it with a greater depth are its children. A row under a branch that is not open stops the app |
| `ontoggle` | `row` | Gets `True` when the user opens the row (a click on the triangle, or Right), `False` when the user closes it (Left). The row does not change until the app sets `open` |
| `bind:open` | `row` | `Bool`: `open` and `ontoggle` in one |

Left on a row that is not open selects its parent. `selection`, `selected`, `onselectionchange`, `onactivate`, `column` children and `sort` are as on a `list`. A place is the index of the row among the rows in sight, so `Lazy.pick(visible(folders, open), places)` gives the items. The selected rows stay selected when rows come and go. An outline has no lazy rows: give only the rows in sight. `lazy` on an each in an outline is the error `LAZY PLACE`. `reorder` is not on an outline, because a drop can go into a row.

The spec roles are `tree` for the outline and `treeitem` for its rows. `(press "ArrowRight")` and `(press "ArrowLeft")` go to the outline of the last row click. Example: `examples/macos/table` (Folders.boink, specs/outline.scm).

## Tiles

`tiles` shows items in a grid, as Finder and Photos do. Each `row` child is one tile. The tiles fill a line, then go on in the next line.

```boink Pictures.boink
<script lang="roc">
import core.Ctx
import core.Lazy

Picture : { id : U64, name : Str }

Model : { pictures : List(Picture), picked : List(U64), opened : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	pictures: (1.U64..<1001).iter().map(|i| { id: i, name: "Photo ${i.to_str()}" }).collect(),
	picked: [],
	opened: "",
}
</script>

<tiles aria-label="Pictures" tile-width={120} tile-height={90} spacing={8} opening-height={300}
	selection={Multiple} onselectionchange={|places| picked = Lazy.pick(pictures, places).map(|p| p.id)}>
	{#each pictures as p (p.id) lazy}
		<row selected={picked.contains(p.id)} onactivate={|_| opened = p.name}>
			<text>{p.name}</text>
		</row>
	{/each}
</tiles>
```

| Attribute or event | On | Values |
|---|---|---|
| `tile-width`, `tile-height` | `tiles` | `U32`, points, more than 0 (96 each). Each tile has this size. The tile holds the row as a horizontal stack. Put a `vstack` in the row for a picture above a name |
| `spacing` | `tiles` | `U32`, points (8): the gap between two tiles. Half of it is around the tiles |
| `selection` | `tiles` | `Mac.Selection`, as on a `list` |
| `onselectionchange` | `tiles` | The places of the selected tiles, from 0, in order |
| `selected` | `row` | `Bool`, as on a `list` |
| `onactivate` | `row` | A double click, or Return on the selected tiles |

`{#each ... lazy}` works as in a `list`: the collection has one item for each place and mounts only the tiles in view. A place that is not mounted shows an empty tile until it comes in view. `onrange` gets the places in view. Tiles have no row animations, and `reorder` is not on tiles yet: use a `list` with `reorder`. `ctx.scroll_to!` scrolls tiles too.

The spec roles are `list` for the tiles and `cell` for a tile. `(scroll LOC FIRST COUNT)` puts the line of place `FIRST` at the top. `(host select-rows "#ID" PLACE...)` selects places, also places that are not mounted. Example: `examples/macos/table` (Pictures.boink, specs/tiles.scm).

To practice this in a small app, do the lesson [Lists](/tutorial/macos/lists).
