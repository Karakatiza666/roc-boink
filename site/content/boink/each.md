---
description: "Show a list with {#each}: keys, the index, other sources than a List, filtered lists, lazy lists and paged lists."
---
<script lang="roc" component>
import Demo
import LiveTodos

Binds : { demo : Demo.State }
</script>

To show a list, use `{#each}`. It repeats its body for each item and names the current one.

<!-- with
Model : { todos : List({ id : U64, text : Str }) }
-->

```boink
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

<LiveTodos bind:demo={demo} />

The `{:else}` part shows when the list is empty. Inside an item you may read and write its fields, so a handler can say `todo.text = "..."`, and `drop(todo)` removes the item from its list.

## Keys

The part in parentheses is the **key**. It identifies each item. When the list changes, Boink uses the keys to find which rows are new and which are removed, and it keeps the other rows. The key is required.

> [!NOTE]
> Give every item a key that does not change, such as an id. Do not use the position. A key that reads the index is the error `EACH KEY`.

## Index and other sources

`{#each SRC as PAT, i (key)}` accepts any value with `iter`: a `List`, `Dict`, `Set` or range. The pattern can be a name, a tuple or a record, and `i` is the position in the shown sequence.

<!-- with
Model : { users : Dict(U64, { name : Str }), stars : U64 }
-->

```boink
{#each users as (id, u), i (id)}
	<li class:odd={i % 2 == 1}>{i}: {u.name}</li>
{/each}

{#each 0..<stars as s (s)}<i>*</i>{/each}
```

| Source | Items can be written |
|---|---|
| A `List` field, plain name | Yes: `row.done = ...`, [`bind:`](/docs/boink/bind), `drop(row)` |
| A `List` field, with a pattern | No |
| `keep_if(f)`, no index | Yes |
| Any other source | No |

A `Dict` or `Set` iterates in insertion order until a `remove`, which may reorder it. The rows are keyed, so they move with it. For a fixed order, sort in a function of the script.

## Filtered lists

`{#each todos.keep_if(f) as t (t.id)}` shows the kept items and keeps them writable, but takes no index. To number the kept items, iterate them: `todos.keep_if(f).iter()`. An edit of a filtered list counts as a full write, so the kept rows are read again.

## Lazy lists

If you write `lazy` after the key, only the rows in view are mounted. Use `lazy` from about a thousand rows. iOS has no lazy lists, so there it is the error `LAZY TARGET`. The box around the list needs a height and `overflow-y: auto`.

<!-- with
import core.Lazy

Model : { rows : List({ id : U64, label : Str }), shown : Lazy.Shown }
-->

```boink
<div id="list" style="height: 240px; overflow-y: auto">
	{#each rows as row (row.id) lazy onrange={|r| shown = r}}
		<p>{row.label}</p>
	{/each}
</div>
```

`onrange` runs when the rows in view change. It receives `start`, `end` (not included) and `len`. A row that is not mounted has no element, so an anchor link cannot reach it. Call `ctx.scroll_to!("#list", Index(5000), Start)` instead. The row that has the focus stays mounted while it is out of view.

## Paged lists

A paged list has more places than the model holds, such as a million rows on a server. The app holds one page of rows in a [load](/docs/boink/loads) and loads the page of the places in view:

```boink People.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Loaded

Person : { id : U64, name : Str }

Model : { first : U64, people : Loaded(U64, List(Person), Http.Error) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { first: 0, people: Loaded.empty({ keep: 4, max_age: 60_000 }) }

# The row of a place whose page is not loaded.
nobody : Person
nobody = { id: 0, name: "Loading" }

get_page! : U64, Io({}) => Try(List(Person), Http.Error)
get_page! = |n, io| Http.get("/api/people?page=${n.to_str()}").send!(io, Http.as_json({}))

# The loaded rows of the page that holds place `at`.
held : Loaded(U64, List(Person), Http.Error), U64 -> List(Person)
held = |cache, at| cache.at(at // 100).ready() ?? []

page = people.at(first // 100).from(get_page!)
</script>

{@load page}
<div style="height: 320px; overflow-y: auto">
	{#each held(people, first) as p (p.id) lazy={{ count: 1_000_000, offset: first // 100 * 100, placeholder: nobody }} onrange={|r| first = r.start}}
		<p>{p.name}</p>
	{/each}
</div>
```

| Part | Rule |
|---|---|
| `count` | The number of places of the list. It can read the model. `onrange` gets it as `len` |
| `offset` | The place of the first item of the each's list, 0 if you do not give it. Place `p` shows item `p - offset` when the list has it |
| `placeholder` | The name of a constant of the script, or `Module.name`: the item of a place that the list does not have. A write of its item does nothing |
| The load | `onrange` writes the first place in view. The key of the load changes, so the page of that place loads. Its rows then replace the placeholders |
| The selection | `Lazy.pick_paged(list, offset, places)` gives the items of the page at the selected places |
| A sort | Put the sort in the key of the load, such as `(sort, page)`. The server gives the sorted page |
| `ctx.scroll_to!` | `Key(k)` finds a row of the loaded page only. `Index(i)` works for every place |
| `expect-law` in a spec | It renders every place. Do not use it with a large `count` |

A paged list is a lazy list of `count` places for the hosts, so it works where lazy lists work: the web, Blitz, DVUI, macOS and Android. The macOS [lazy lists](/docs/macos/lazy-lists#paged-lists) page shows it in a table.
