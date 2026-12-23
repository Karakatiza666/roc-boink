---
title: Counter
tags: [count, demo]
---
<script lang="roc">
import core.Ctx

# A template in markdown: the markdown plugin of Build.roc gives boink its `.boink` text.
Model : { n : I64 }

# The first model. `meta`, from the front matter, is in the `<script public>` that the
# plugin writes.
init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }
</script>

# Counter

<main>
	<p id="count">{n}</p>
	<button id="add" onclick={|_| n = n + 1}>Add</button>
</main>

Press *Add* to count, or read [the guide](https://example.com/guide "Guide").
The count is <b>{n}</b>, twice that is {n * 2}; a brace: \{.

A list:

- one < two & three
- four

> A quote.

```roc
x = { a: 1 }
```

## The table

| Name | Value |
|:-----|------:|
| now  | {n} |
| next | {n + 1} |
| a \| b | *c* |
