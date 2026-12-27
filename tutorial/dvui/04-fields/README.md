# 4. Fields

Each kind of input has one binding that connects it to a field of the model. The Basics show [`bind:value` and `bind:checked`](../../basics/05-inputs), and DVUI adds its own elements.

Run it in your project as in [lesson 1](../01-first-window).

```html
<text_input bind:value={name} placeholder="Your name" a11y="Name" width="fill" />
<checkbox bind:checked={news}>Send me news</checkbox>
<label>Volume: {volume}</label>
<slider bind:value={volume} min="0" max="10" step="1" width="fill" />
<select bind:selected={language} a11y="Language">
	<option key="en">English</option>
	<option key="de">German</option>
</select>
<radio_group bind:selected={plan} a11y="Plan">
	<option key="free">Free plan</option>
	<option key="pro">Pro plan</option>
</radio_group>
```

| Element | Binding | Type of the field |
|---|---|---|
| `text_input` | `bind:value` | `Str` |
| `checkbox` | `bind:checked` | `Bool` |
| `slider` | `bind:value` | `F64` |
| `select`, `radio_group` | `bind:selected` | `Str` |

A `<select>` is a drop-down list, and a `<radio_group>` shows all choices at once. Each `<option>` has a `key`. The field contains the key of the chosen option, not its text.

A `<slider>` goes from `min` to `max` in steps of `step`. The `placeholder` of a `<text_input>` shows while the field is empty.

The last label reads three fields, so it changes when you use the inputs.

For all elements, see [Templates on DVUI](../../../site/content/dvui/templates.md).

## Try it

- Add `<option key="fr">French</option>` to the `<select>`.
- Change `step="1"` to `step="0.5"` and move the slider.
- Add `<toggle bind:checked={news} a11y="News" />`. It changes together with the checkbox.

Next: [5. Long lists](../05-long-lists)
