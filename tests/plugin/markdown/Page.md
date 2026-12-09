<script lang="roc">
import core.Ctx

# A template in markdown: the markdown plugin of Build.roc gives boink its `.boink` text.
Model : { n : I64 }
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }
</script>

# Counter

<main>
	<p id="count">{n}</p>
	<button id="add" onclick={|_| n = n + 1}>Add</button>
</main>

Press *Add* to count, or read [the guide](https://example.com/guide "Guide").
The count is <b>{n}</b>.

A list:

- one < two & three
- four

> A quote.

```roc
x = { a: 1 }
```
