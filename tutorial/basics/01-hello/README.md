# 1. Hello

A Boink page is a `.boink` file. It looks like HTML, with two additions: a `<script>` that describes your data, and `{curly braces}` that put Roc values into the page.

```html
<script lang="roc">
import core.Ctx

Model : { name : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "world" }
</script>

<main>
	<h1>Hello, {name}!</h1>
	<p>Shouting: {name.with_ascii_uppercased()}</p>
</main>
```

Everything your page knows lives in one value, the **model**. Here it is a record with one field, `name`. The script says what the model looks like, and `init!` makes the first model when the page starts. Boink knows the name `init!`, so `app.roc` can use it with no other word.

In the markup, `{name}` shows the field `name`. Between the braces you can write any Roc expression, so `{name.with_ascii_uppercased()}` shows `name` in capitals.

A page has exactly one root element, so we wrap the content in `<main>`.

The file `app.roc` next to it connects the page to the web platform. It is the same in all the basics, and you can leave it alone.

## Try it

- Change `"world"` to your name and save. The page updates.
- Show `{name.concat("!")}` in a paragraph.
- Delete `<main>` and read the error that boink gives you.

Next: [2. State](../02-state)
