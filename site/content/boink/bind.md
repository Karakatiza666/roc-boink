---
description: "Connect an input to a field of the model with bind:value, bind:checked and bind:group, typed by the field."
---

`bind:` connects a control to a place in the [model](/docs/boink/model), both ways. The control shows the value, and a change by the user writes it.

```boink Page.boink
<script lang="roc">
import core.Bind
import core.Ctx

Model : {
	name : Str,
	age : Bind.Entry(U8),
	news : Bool,
	size : [Small, Large],
	extras : List(Str),
}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", age: Ok(20), news: Bool.False, size: Small, extras: [] }
</script>

<main>
	<input bind:value={name} />
	<input type="number" bind:value={age} />
	<input type="checkbox" bind:checked={news} />

	<select bind:value={size}>
		<option value={Small}>Small</option>
		<option value={Large}>Large</option>
	</select>

	<input type="checkbox" value="Milk" bind:group={extras} />
	<input type="checkbox" value="Sugar" bind:group={extras} />

	<p>{name}, {(age ?? 0).to_str()}, {Str.inspect(size)}, {Str.inspect(extras)}</p>
</main>
```

## What binds what

| Control | Form | Field type |
|---|---|---|
| Text input, `textarea` | `bind:value` | `Str`, or `Bind.Entry(t)` |
| `type="number"` | `bind:value` | `Bind.Entry(n)`, `n` a number type |
| `date`, `time`, `datetime-local`, `month`, `week` | `bind:value` | `Bind.Entry(t)`, such as `Bind.Entry(Date)` |
| `type="range"` | `bind:value` | A number type |
| Checkbox | `bind:checked` | `Bool` |
| `select` | `bind:value` | The type of the options' `value={...}`, or a `List` with `multiple` (not on Blitz) |
| Radio buttons | `bind:group` | The type of their `value` |
| Checkboxes with one list | `bind:group` | A `List` of the values |

`Bind.Entry(t)` is `Try(t, [Empty, Bad(Str)])`. An input can contain text that is not yet a number, so the field keeps what the user typed. Read it with `??`, as `age ?? 0` in the sample. The field type decides how the text is read, and a wrong pair is the error `BIND TYPE`, which names the type to use.

## Paths

The target of a bind is a place: a field, or a field of an item of a [list](/docs/boink/each), such as `bind:checked={row.done}`. An expression such as `name.trim()` is the error `BIND`.

A handler for the same event on the control, such as `oninput` on a text input, runs after the bind has written. The handler therefore reads the new value.

## On a component

`bind:count={total}` on a [component](/docs/boink/bindable-props) lets the component write your field. For fields of a form, with rules and errors, see [forms](/docs/boink/forms).

## Errors

| Error | Cause |
|---|---|
| `BIND` | Not a path, a bind that does not exist, such as `bind:this`, or `bind:value` or `bind:checked` on a radio button (use `bind:group`) |
| `BIND TYPE` | A field type that the control cannot fill |

## Other platforms

| Platform | Binds |
|---|---|
| [DVUI](/docs/dvui/templates) | `bind:value` (`text_input`, `text_area`, `slider` with `F64`), `bind:checked` (`checkbox`, `toggle`), `bind:selected` (`select`, `radio_group`, `tabs`) |
| macOS | `bind:value` (`text-field`, `text-area`, `search-field`, `combo-box`, `token-field`, `editable-text`, `slider`, `stepper`, `dropdown`, `segmented`, `tabs`, `date-picker`, `time-picker`, `color-picker`), `bind:checked` (`checkbox`, `switch`), `bind:open` (`disclosure`), `bind:group` (`radio`, `checkbox`) |
| [Phones](/docs/mobile/controls) | `bind:value` (`text-field`, `picker`, `slider`), `bind:checked` (`checkbox`, `switch`) |

DVUI and phones have no `bind:group`.
