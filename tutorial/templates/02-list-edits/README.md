# 2. List edits

This lesson shows how to write to a list so that Boink updates only the changed rows. A list can be long, and when one row changes, the page should not look at all the others. Some ways of writing a list tell boink what changed.

```html
<button onclick={|_| rows = rows.append({ id: next, label: "Dish ${next.to_str()}", votes: 0 }); next = next + 1}>Add</button>
<button onclick={|_| rows = rows.drop_at(0)}>Remove first</button>
<button onclick={|_| rows = rows.map(|r| { ..r, votes: 0 })}>Reset votes</button>
<button onclick={|_| rows = reset(rows)}>Reset, the slow way</button>
```

Inside a row, the buttons are these:

```html
<button onclick={|_| row.votes = row.votes + 1}>Vote</button>
<button onclick={|_| drop(row)}>Remove</button>
```

Inside `{#each}`, `row` is the item itself. `row.votes = ...` changes one field of one row, and `drop(row)` removes it.

Outside of `{#each}`, call a method of the list itself on the right side, as in `rows = rows.append(...)`. You can also use `drop_at`, `map`, `prepend`, `concat`, `insert`, `swap`, `update`, `set`, `keep_if`, `drop_if` and `[]`. boink reads the statement and adds, removes or refreshes only the rows that changed.

`rows = reset(rows)` gives the same page, but boink cannot tell what `reset` changed. So it refreshes every row. `boink explain` shows the difference:

```sh
boink explain Page.boink
```

Among its lines are these two, for the two reset buttons:

```
Page.boink:18:23  map  rows  reports the changed items (`patch`), compares rows.id rows.label rows.votes
Page.boink:19:23  note  rows  a full write of `rows`: its eaches refresh in full; write `rows = rows.map(...)` to refresh only the changed items
```

This works for a handler at the top of the page, with one list per handler. The full rules are in [GUIDE.md](../../../docs/GUIDE.md#writing-lists-edit-statements).

## Try it

- Add a button with `rows = rows.prepend(...)`, so that the new dish goes to the top.
- Add a button with `rows = rows.swap(0, 1)` and vote for a dish first.

Next: [3. Reducers](../03-reducers)
