---
description: "Use the buttons, text fields, checkboxes, switches, pickers and sliders of a Boink phone app, and connect them to the model with bind:."
---

The controls are the ones of the system, so they look different on Android and iOS with the same code. [`bind:`](/docs/boink/bind) connects a control to a field of the model.

```boink Settings.boink
<script lang="roc">
import core.Ctx

Model : { name : Str, loud : Bool, volume : U8, size : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", loud: Bool.False, volume: 3, size: "M" }
</script>

<scroll spacing={12} padding={All(16)}>
	<text-field bind:value={name} placeholder="Name" />
	<switch title="Shout" bind:checked={loud} />
	<slider min={0} max={10} bind:value={volume} />
	<picker choices={["S", "M", "L"]} bind:value={size} />
	<text>Hello, {if loud name.with_ascii_uppercased() else name} ({size}, {volume})</text>
</scroll>
```

| Element | Bind | Sends |
|---|---|---|
| `<button>` | none | `click`. `variant`: `Filled`, `Tonal`, `Outlined`, `Text`, `Elevated` |
| `<text-field>` | `bind:value`, a `Str` | `input`, with the whole text |
| `<checkbox title="...">` | `bind:checked`, a `Bool` | `change`, `"true"` or `"false"` |
| `<switch title="...">` | `bind:checked`, a `Bool` | `change`. On iOS it looks like a checkbox |
| `<slider>` | `bind:value`, a number | `input` at each step |
| `<picker>` | `bind:value` | `change`, with the chosen title |

The controls take `enabled={...}`. A click handler on a checkbox, switch, slider, text field or picker is a compile error that names the event to use. There are no radio buttons, so use a `<picker>`.

## Slider

A `<slider>` goes from `min` (0) to `max` (100) in steps of `step` (1). A field of whole numbers needs a whole `min` and `step`. `step={0}` lets the slider move freely.

## Picker with other values

`choices` are the titles. With `values`, the model holds the value at the place of the chosen title:

```boink Level.boink
<script lang="roc">
import core.Ctx

Model : { level : U8 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { level: 1 }
</script>

<picker choices={["Low", "High"]} values={[1, 2]} bind:value={level} />
```

## Text fields

| Attribute | Meaning |
|---|---|
| `placeholder` | Text that shows while the field is empty |
| `secure` | Hides the text, for a password. One line only |
| `keyboard` | `Text`, `Number`, `Decimal`, `Email`, `Phone`, `Url`. It does not check the text |
| `lines` | The rows of the field. More than 1 accepts line breaks |
| `autofill` | `Username`, `Password`, `NewPassword`, `OneTimeCode`, `Email`, `Name`, `Phone` |

## Forms

In a `<form>`, the keyboard's Done key or a `<button submit>` sends `submit` to the form's `onsubmit`.

## Scroll from code

`ctx.scroll_to!("#page", Key("top"), Start)` scrolls a `<scroll>` to the element with that `id`.
