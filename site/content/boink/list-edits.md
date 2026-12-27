---
description: "Change long lists so that only the affected rows are updated: append, drop, map, keep_if and more."
---

Some ways to write a list tell Boink what changed in it. Boink then updates only those rows. Write the list's own method on the right side of `=`:

```boink Page.boink
<script lang="roc">
import core.Ctx

Row : { id : U64, label : Str, votes : U64 }

Model : { rows : List(Row), next : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: [{ id: 1, label: "Soup", votes: 0 }], next: 2 }
</script>

<main>
	<button onclick={|_|
		rows = rows.append({ id: next, label: "Dish ${next.to_str()}", votes: 0 })
		next = next + 1
	}>Add</button>
	<button onclick={|_| rows = rows.map(|r| { ..r, votes: 0 })}>Reset votes</button>
	<button onclick={|_| rows = rows.drop_if(|r| r.votes == 0)}>Remove the rest</button>
	<ul>
		{#each rows as row (row.id)}
			<li>
				{row.label}: {row.votes}
				<button onclick={|_| row.votes = row.votes + 1}>Vote</button>
				<button onclick={|_| drop(row)}>Remove</button>
			</li>
		{/each}
	</ul>
</main>
```

Inside `{#each}`, `row.votes = ...` changes one field of one row, and `drop(row)` removes the row.

## The statements

| Statement | What is updated |
|---|---|
| `rows = rows.append(x)`, `prepend`, `concat(more)`, `insert(i, x)` | The new rows appear |
| `rows = rows.drop_at(i)` | One row is removed |
| `rows = rows.swap(i, j)` | Two rows move |
| `rows = rows.update(i, f)`, `set(i, x)` | Row `i` |
| `rows = rows.map(f)`, `map_with_index(f)` | The rows that `f` changed |
| `rows = rows.keep_if(p)`, `drop_if(p)` | The dropped rows are removed |
| `rows = []` | All rows are removed |

With an index that is out of range, `drop_at`, `swap`, `insert`, `update` and `set` leave the list as it is.

Any other write, such as `rows = reorder(rows)` or `model = reset(model)`, is correct too, but every row is read again.

## When rows are updated one by one

| Condition | Detail |
|---|---|
| Where the handler is | At the top of the template, not in an item or a component |
| How many lists | One list for each handler. A second one is a full write |
| Which `{#each}` | One over the field itself, not inside another `{#each}`. A [filtered one](/docs/boink/each#filtered-lists) reads its rows again |
| The function of `map` and the others | It does not read the list that it writes |
| The type of a row | A record of numbers, strings, booleans, tags, records and lists. A nominal or opaque type is a full write |

In `map`, return the row itself when nothing changes in it, and keep the key: `if r.id == picked { ..r, votes: 0 } else r`.

## Check it

```sh
boink explain Page.boink
```

For each such statement, the report states whether the statement reports the changed rows, or why it is a full write. The report also shows a full write that a `map` could replace.

The web, Blitz, DVUI and macOS update single rows in this way. For a list with thousands of rows, see also [lazy lists](/docs/boink/each#lazy-lists).
