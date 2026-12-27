# 11. Bindable props

A component often needs to change something that belongs to its parent. A stepper changes a number, and the parent owns the number. Such a value is a bindable prop, and the component declares it in `Binds`.

`Stepper.boink`:

```html
<script lang="roc" component>
Binds : { n : I64 }

Props : { label : Str }
</script>

<span>
	{label}
	<button onclick={|_| n = n - 1}>-</button>
	<b>{n}</b>
	<button onclick={|_| n = n + 1}>+</button>
</span>
```

In `Page.boink`:

```html
<Stepper label="Adults" bind:n={adults} />
<Stepper label="Kids" bind:n={kids} />
<p>Table for {adults + kids}.</p>
```

Inside the component, you read and write `n` like any field. In the parent, `bind:n={adults}` connects the `n` of the component to the `adults` field of the parent. So a click in the stepper writes the parent's model, and the paragraph below changes.

The same component serves both fields, and the parent can write them too: the "No kids" button sets `kids = 0`, and the second stepper shows it.

Props are for values that flow down. Binds are for values that can flow back up. Every field of `Binds` needs a `bind:` where you use the component.

## Try it

- Add a third stepper, `Dogs`, and add it to the total.
- Add a prop `step : I64` and use it in the buttons.

Next: [12. Slots](../12-slots)
