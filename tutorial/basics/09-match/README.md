# 9. Match

When a value has several shapes, model it with a Roc tag union and show it with `{#match}`.

```html
<script lang="roc">
import core.Ctx

Load : [Idle, Loading, Loaded(Str), Failed(Str)]

Model : { load : Load }
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { load: Idle }
</script>

<main>
	<button onclick={|_| load = Loading}>Load</button>
	<button onclick={|_| load = Loaded("42 items")}>Succeed</button>
	<button onclick={|_| load = Failed("no network")}>Fail</button>
	{#match load}
		{:case Idle}
			<p>Press Load.</p>
		{:case Loading}
			<p>Loading...</p>
		{:case Loaded(text)}
			<p>Got {text}.</p>
		{:case Failed(why)}
			<p>Failed: {why}</p>
	{/match}
</main>
```

`Load` says: the page is idle, loading, loaded with some text, or failed with a reason. Nothing else. There is no state where it is loading and also failed.

Each `{:case}` holds a Roc pattern, and the names in it, like `text`, are available in that case only. Roc checks the cases for you. If you forget one, or add a tag and do not handle it, you get an error before the page runs.

This is the usual way to model anything that is a stage of something: a request, a form that is editing or saving, a game that is waiting or playing.

## Try it

- Add a tag `Empty` to `Load` and see the error. Then add its `{:case}`.
- Give `Failed` a second part, a retry count, and show it.

Next: [10. Components](../10-components)
