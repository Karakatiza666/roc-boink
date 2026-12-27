---
description: "Show one case for each tag of a tag union with {#match}, and write into the payload of a case."
---

`{#match}` shows one case for each shape of a value. Use it with a tag union, so that each state has its own markup.

```boink Page.boink
<script lang="roc">
import core.Ctx

Row : { id : U64, label : Str, done : Bool }

Model : { page : [Loading, Loaded(Str, List(Row)), Failed(Str)] }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { page: Loaded("Errands", [{ id: 1, label: "Post", done: Bool.False }]) }
</script>

<main>
	{#match page}
		{:case Loading}
			<p>Loading</p>
		{:case Loaded(title, rows)}
			<section>
				<input bind:value={title} />
				<h1>{title}</h1>
				<ul>
					{#each rows as row (row.id)}
						<li><input type="checkbox" bind:checked={row.done} /> {row.label}</li>
					{/each}
				</ul>
			</section>
		{:case Failed(reason)}
			<p role="alert">{reason}</p>
	{/match}
</main>
```

## Cases

`{:case pattern}` takes any Roc pattern: a tag with its arguments, `_`, or `A | B`. A case may have a condition, `{:case Loaded(_, rows) if rows.len() == 0}`. The first case that matches is shown.

The cases must cover every value. Roc reports a missing one at the `{#match}`. So when you add a tag to the union, Roc reports each place that must handle it. There is no `{:else}`, so write `{:case _}`.

## Names in a pattern

A name in a pattern, such as `title`, is in scope in its case. While the case stays the same, its elements stay, and a change of a payload updates only the places that read it.

A name that is directly an argument of a tag, matched on a field of the model, can be written. A handler, [`bind:`](/docs/boink/bind) and a list over it write into the tag, as `title` and `rows` do in the sample.

These names are read-only: a name in an or-pattern, after `as`, in a record or list pattern, and any name when the matched value is an expression or the whole `model`.

A name in a pattern must not be the name of a field or of another name of the template.

## Errors

| Error | Cause |
|---|---|
| `MATCH` | No value, no case, a case with no pattern, or markup before the first `{:case}` |
| `MATCH ELSE` | `{:else}` in a match |
| `MATCH WRITE` | A write to a read-only name |
| `MATCH EACH` | A handler with [`ctx`](/docs/boink/ctx) in an item of a list over a payload. Put it outside the list |
| `NAME CLASH` | A pattern name that is taken |
| `non exhaustive match`, `redundant pattern` (from Roc) | A tag with no case, or a case that can never match (a warning) |

The block works on the web, Blitz, DVUI, macOS and phones.
