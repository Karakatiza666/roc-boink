---
description: "Show that a phone app is busy with the native spinner or a progress bar, using the progress element."
---

`<progress>` is the native busy indicator and the native bar of Android and iOS. With `indeterminate` it is a spinner. With `value` it is a bar.

```boink Upload.boink
<script lang="roc">
import core.Ctx

Model : { sent : U64, total : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { sent: 0, total: 10 }
</script>

<column spacing={12} padding={All(16)}>
	<progress value={sent} max={total} indeterminate={total == 0} aria-label="Upload" width={Fill} />
	<button onclick={|_| sent = sent + 1}>Send one</button>
</column>
```

| Attribute | Value | Meaning |
|---|---|---|
| `indeterminate` | none, or a `Bool` | A spinner; `value` and `max` are ignored |
| `value` | a number | The done part. Without it, 0 |
| `max` | a number | The whole. Without it, 100 |

A number goes in braces: `value="3"` is the error `TYPED ATTRIBUTE`.

| Case | Result |
|---|---|
| `value` under 0 | An empty bar |
| `value` over `max` | A full bar |
| `max` of 0 or less | An empty bar. Use `indeterminate={total == 0}` when the total is unknown |

Give a bar `width={Fill}` to have the same width on both systems. A spinner keeps its size. The color is the `primary` color of the [palette](/docs/mobile/elements#values). Give a name in `aria-label` for screen readers.

## While something loads

Show a spinner as the pending part of an [`{#await}`](/docs/boink/await):

```boink Fetch.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io

Model : { page : Str }

load! : Str, Io({}) => Try(Str, Http.Error)
load! = |p, io| Http.get("https://example.com/${p}").send!(io, Http.as_text)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { page: "" }
</script>

<column padding={All(16)}>
	{#await |io| load!(page, io)}
		<progress indeterminate aria-label="Loading" />
	{:then body}
		<text>{body}</text>
	{:catch err}
		<text>{Str.inspect(err)}</text>
	{/await}
</column>
```

Use `<progress indeterminate>` for a busy mark, not a turning image. For a pulse or a skeleton, use a [loop](/docs/mobile/animation#loops).
