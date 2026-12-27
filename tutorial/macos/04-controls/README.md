# 4. Controls

A form is a set of native controls that write to the model, and one place that handles the submit.

```html
	<form spacing={12} align={Fill} onsubmit={|_| model = place(model)}>
		<text-field bind:value={name} placeholder="Your name" />
		<dropdown choices={["Coffee", "Tea", "Cocoa"]} bind:value={drink} aria-label="Drink" />
		<segmented choices={["Small", "Large"]} bind:value={size} aria-label="Size" />
		<hstack spacing={8}>
			<text>Sugar</text>
			<slider min={0} max={5} bind:value={sugar} width={Fill} aria-label="Sugar" />
			<text design={MonospacedDigits}>{sugar}</text>
		</hstack>
		<checkbox title="To go" bind:checked={to_go} />
		<button submit role={Default}>Order</button>
	</form>
```

| Element | What the user does | What `bind:` writes |
|---|---|---|
| `<text-field>` | types a line | a `Str` |
| `<dropdown>` | picks from a pop-up button | the title, a `Str` |
| `<segmented>` | picks one segment | the title, a `Str` |
| `<slider>` | drags | a whole number |
| `<checkbox>` | checks a box | a `Bool` |

`bind:` works as in [Inputs](../../basics/05-inputs). `placeholder` is the gray text of an empty field, and `title` is the text beside a checkbox. `aria-label` names a control for screen readers.

A `<form>` is a vertical stack that sends `submit`. It does so when the user presses Return in a text field, or clicks a button with `submit`. `role={Default}` makes "Order" the default button, so Return presses it.

In a handler, `model` is the whole model. `model = place(model)` replaces it with the result of the script function `place`.

A control sends its own events, and only a button sends `click`. `onclick` on a checkbox is an error. See [Events and shortcuts](../../../site/content/macos/events.md).

## Try it

- Add `"Juice"` to the choices of the dropdown.
- Change `max={5}` of the slider to `max={10}`.

Next: [5. Lists](../05-lists)
