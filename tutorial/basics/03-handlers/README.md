# 3. Handlers

A handler is a list of statements. It reads the model, writes fields, and may use `if`.

```html
<script lang="roc">
import core.Ctx

Model : { count : I64, step : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, step: 1 }
</script>

<main>
	<p>{count}</p>
	<button onclick={|_| count = count - step}>-</button>
	<button onclick={|_| count = count + step}>+</button>
	<button onclick={|_| {
		step = step + 1
		count = 0
	}}>Faster, from zero</button>
	<button onclick={|_| if count > 0 { count = 0 }}>Reset</button>
</main>
```

One statement needs no braces: `count = count + step`. For several, wrap them in `{ ... }` and write one per line, as the third button does.

A handler is really a function from the old model to the new one: `Model -> Model`. The assignments are a short way to say "give me the model with this field changed". That is why a handler cannot sneak a change anywhere else: the model it returns is the only thing it can change.

Handlers like these are **pure**: they only compute. The next lessons add handlers that talk to the outside world.

A handler can also call a function of your script that does the writing. The templates track shows how: [Templates, 3. Reducers](../../templates/03-reducers).

## Try it

- Make a button that doubles `count`.
- Make "Reset" also put `step` back to `1`.
- Make `-` stop at zero, so `count` never goes below it.

Next: [4. Context](../04-ctx)
