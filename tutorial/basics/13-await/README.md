# 13. Await

With `{#await}`, the page shows one thing while a task runs and another when it ends, so slow work does not freeze the page.

```html
<script lang="roc">
import core.Ctx
import core.Io

Model : { n : U64 }

square! : U64, Io({}) => Try(U64, [Canceled])
square! = |n, io| {
	io.sleep!(800)?
	Ok(n * n)
}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 3 }
</script>

<main>
	<button onclick={|_| n = n + 1}>n = {n}</button>
	{#await |io| square!(n, io)}
		<p>Thinking...</p>
	{:then answer}
		<p>{n} squared is {answer}.</p>
	{/await}
</main>
```

A task is a function that gets an `io` value, which has the effects that a task may use, such as `io.sleep!` here. The task returns `Ok(value)` or `Err(error)`. The block shows its first part while the task runs, then the `{:then}` part with the value.

The task reads `n`. When `n` changes, Boink cancels the old task and starts a new one. For this reason, the error type has `Canceled`. Click the button a few times. You never see an old answer next to a new `n`.

A real task would call `Http.get(url).send!` to fetch something from the network. The web lessons do that. Add `{:catch err}` to show a failure. When several places need the same data, or the data should be kept, use a load: [Data, 1. Loads](../../data/01-loads).

## Try it

- Change the delay.
- Make the task fail when `n` is 5: `Err(TooBig)` in the error type, then add `{:catch}`.

Next: [14. Styles](../14-styles)
