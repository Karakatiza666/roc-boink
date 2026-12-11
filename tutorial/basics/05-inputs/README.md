# 5. Inputs

Form fields connect to the model with `bind:`.

```html
<main>
	<input placeholder="Your name" bind:value={name} />
	<label>
		<input type="checkbox" bind:checked={loud} />
		Shout
	</label>
	<p>Hello, {if loud name.with_ascii_uppercased() else name}</p>
</main>
```

`bind:value={name}` does two things. It shows the field `name` in the input, and it writes what you type back into `name`. `bind:checked={loud}` does the same for a checkbox and a `Bool`.

The paragraph is the proof: it reads the same fields, so it changes while you type. There is no separate "form state" to copy out of. The model is the only truth.

The hole in the paragraph is a Roc `if`. In Roc, `if` is an expression that gives a value, so it fits anywhere a value does.

You can also write the two halves yourself: `value={name}` and `oninput={|e| name = e}`. `bind:` is shorthand for exactly that pair.

## Try it

- Add a second input for a last name and greet with both.
- Add `disabled={name == ""}` to a button, so it only works once there is a name.

Next: [6. If](../06-if)
