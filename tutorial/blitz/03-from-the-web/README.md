# 3. What does not carry over

Blitz is not a browser. Each web feature that it lacks has a replacement in your model and your markup. For example, a date field and a list with several choices become a checked text field and checkboxes.

```roc
is_date : Str -> Bool
is_date = |text|
	match text.split_on("-") {
		[year, month, day] => has_number(year, 4, 2000, 2100) and has_number(month, 2, 1, 12) and has_number(day, 2, 1, 31)
		_ => Bool.False
	}
```

```html
<p><input placeholder="YYYY-MM-DD" bind:value={date} /></p>
{#if date != "" and !is_date(date)}
	<p class="problem">Write the date as YYYY-MM-DD.</p>
{/if}
<p><label><input type="checkbox" value="breakfast" bind:group={extras} /> Breakfast</label></p>
<p><label><input type="checkbox" value="parking" bind:group={extras} /> Parking</label></p>
<button disabled={!is_date(date)} onclick={|_| booking = "Booked ${date} ${Str.join_with(extras, ", ")}"}>Book</button>
```

The model keeps the text of the date, and `is_date` decides whether it is a date. `bind:group` connects checkboxes to a list: `extras` contains the `value` of each checked box.

| Web feature | On Blitz | What to do |
|---|---|---|
| Address bar and history | There is none | Draw a Back button ([lesson 12](../12-pages)) |
| `<img>`, `<link>` or `url()` from the network | Nothing is downloaded | Put the file into the program ([lesson 11](../11-images)) |
| `localStorage` | `Stored.local` writes a file | [Lesson 10](../10-settings) |
| JavaScript and `<boink:port>` | A port other than `boink.nav` is the error SUBSCRIPTION | Call the platform ([lesson 9](../09-clipboard)) |
| `type="date"`, `time`, `color` | An empty box with no picker | Use a text field and check it |
| `type="number"` | The box has no size of its own, so it shows no text | Give it a `width` and a `height` in CSS |
| `<select multiple>` | The error REFUSED ATTRIBUTE | Use checkboxes |
| `contenteditable` | The element takes no focus | Use a `<textarea>` |
| `popover` | The button opens nothing | Use `{#if}` or a [dialog](../04-dialogs) |
| `pattern`, `maxlength`, `type="email"` | Not checked. `required` is | Check the value in your code |

These CSS properties and elements showed no effect in a Blitz window:

| Feature | What you see |
|---|---|
| `filter`, `backdrop-filter` | No blur and no gray |
| `column-count`, `writing-mode` | One column of horizontal text |
| `float` | The text runs under the floating box |
| `text-overflow: ellipsis` | The text is cut with no dots |
| `-webkit-line-clamp` | All lines show |
| `<progress>`, `<meter>` | Nothing. Draw a `<div>` with a `style:width` instead |

See [HTML and CSS in a window](../../../site/content/blitz/html-css.md) and [Form fields](../../../site/content/blitz/form-fields.md).

## Try it

- Add a third checkbox, "Late checkout", with the same `bind:group`.
- Add `<input type="date" />` to the page and compare it with the text field.

Next: [4. Dialogs](../04-dialogs)
