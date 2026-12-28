---
description: "See how form fields in a Blitz window follow the model, with undo and redo, range sliders, select boxes and file inputs."
---

Inputs connect to the model as on the web, with [`bind:`](/docs/boink/bind) or with a handler. [Forms](/docs/boink/forms) work too. This page describes how the fields of a Blitz window behave.

```boink Signup.boink
<script lang="roc">
import core.Ctx

Model : { name : Str, size : Str, volume : U8, news : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", size: "M", volume: 30, news: Bool.False }
</script>

<main>
	<input placeholder="Name" bind:value={name} />
	<select bind:value={size}>
		<option value="S">Small</option>
		<option value="M">Medium</option>
	</select>
	<input type="range" min="0" max="100" bind:value={volume} />
	<label><input type="checkbox" bind:checked={news} /> Send news</label>
	<p>{name}, {size}, {volume}</p>
</main>
```

## A field shows the model

When the user edits a field and a handler of that field runs, the field then shows what the model contains:

| The handler | The field |
|---|---|
| Keeps the edit | The text and the caret stay |
| Refuses it (the model stays as it was) | The edit is removed |
| Changes it, such as to upper case | Shows the model's text |

A field with no handler keeps what the user typed.

> [!NOTE]
> The `input` handler of a field must immediately write the field's own value. A handler that stores a number cannot take "-" or "1.", which are not numbers yet. Keep the text in the model and parse it where you use it.

## Undo and redo

In a text input or a textarea, Ctrl+Z undoes, and Ctrl+Shift+Z or Ctrl+Y redo. Each field has its own history.

## Controls that Blitz draws

| Control | Behavior |
|---|---|
| `<input type="password">` | One bullet for each character. The value is the text. Nothing copies or cuts from the field, and word keys and a double click take the whole text. On Wayland the input method is told that the field is a password. On X11, Windows and macOS it is not |
| `<input type="range">` | Arrows, Page Up, Page Down, Home and End move it. A change sends `input`, and a key or the end of a drag sends `change`. There is no vertical range and there are no tick marks |
| `<select>` | The list opens over the window and supports arrow keys and type-ahead. It has its own look, not the system's |
| `<progress>` | A bar in the `accent-color`. With no `value` it shows a short bar in the middle that does not move |
| `<meter>` | A green, yellow or red bar, by `low`, `high` and `optimum`. `accent-color` does not change it |
| `<input type="file">` | A "Choose file" button that opens the system's chooser. A file that the user drops on it is picked |

`<select multiple>` and a `size` over 1 show a list of one choice. Written as a literal in a template, they are the compile error `REFUSED ATTRIBUTE`.

## Checks that differ

Blitz checks only `required`, on a text field, a textarea, a checkbox and a radio button. It does not check `pattern`, `min`, `max`, `step` or the format of an email, and shows no message. `readonly` and `maxlength` are not enforced. Check the values in your code, for example with [a form schema](/docs/boink/forms).
