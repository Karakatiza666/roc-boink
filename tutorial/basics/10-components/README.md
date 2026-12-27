# 10. Components

A component is a `.boink` file that you can use as a tag.

`Greeting.boink`:

```html
<script lang="roc" component>
Binds : {}

Props : { who : Str, excited : Bool }
</script>

<p class="greeting">
	Hello, {who}{if excited "!" else "."}
</p>
```

`Page.boink`:

```html
<script lang="roc">
import core.Ctx
import Greeting

Model : { names : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { names: ["Ada", "Grace", "Linus"] }
</script>

<main>
	<Greeting who="everyone" excited={Bool.True} />
	{#each names as n (n)}
		<Greeting who={n} excited={Bool.False} />
	{/each}
</main>
```

The word `component` on the script marks the file as a component. A component declares its inputs, which are called **props**, in a record called `Props`. A prop is read-only: you pass it a value, and the component shows it. `who="everyone"` passes a string. With braces, as in `who={n}`, you can pass any Roc expression.

`Binds` is for the data that a component may change. `Greeting` changes nothing, so its `Binds` is empty. The next lesson uses `Binds`.

The tag name is the file name, so it starts with a capital letter. You `import` the component in the script of the page that uses it.

## Try it

- Add a prop `shout : Bool` and show `who` in capitals when it is set.
- Use `<Greeting>` in a list of three names that you keep in the model.

Next: [11. Bindable props](../11-bindable)
