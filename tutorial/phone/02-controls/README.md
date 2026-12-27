# 2. Controls

Phones have their own switches, sliders and text fields. They connect to the model with `bind:`, as form inputs do.

```html
<scroll spacing={12} padding={All(16)}>
	<text-field bind:value={name} placeholder="Name" />
	<switch title="Shout" bind:checked={loud} />
	<slider min={0} max={10} bind:value={volume} />
	<text text-style={TitleLarge}>Hello, {if loud name.with_ascii_uppercased() else name}</text>
	<text>Volume: {volume}</text>
</scroll>
```

A `<column>` does not scroll: what is past the end of the screen is cut off. `<scroll>` is a column that scrolls, so use it for a page that can grow higher than the screen.

`<text-field>` writes what you type into `name`. `<switch>` is bound to a `Bool` with `bind:checked`. `<slider>` is bound to a number with `bind:value`, and goes from `min` to `max` in steps of 1.

The model is still the only truth: the greeting reads the same fields that the controls write, so it changes while you type or drag.

These are the controls of Android or of iOS, so they look different on each, with the same code.

A text field can ask for a special keyboard, hide a password or take several lines. See [Phone elements](../../../docs/GUIDE.md#phone-elements-scroll-switch-slider-and-text-field).

## Try it

- Let the slider go from 0 to 100 in steps of 10: `max={100} step={10}`.
- Add `secure={loud}` to the text field, so the switch also hides the name.

Next: [3. Stack](../03-stack)
