# 1. Hello

This lesson shows a first Boink page, which is a `.boink` file. Such a file looks like HTML with a `<script>` that describes your data, and `{curly braces}` that put Roc values into the page.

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

All the data of your page is in one value, the **model**. Here the model is a record with one field, `name`. The script declares the type of the model, and `init!` makes the first model when the page starts. The name `init!` has a fixed meaning for boink, so `app.roc` can use it and you do not have to make it public.

In the markup, `{name}` is a hole. It shows the field `name`. Between the braces you can write any Roc expression that gives a string or a number, so `{name.with_ascii_uppercased()}` shows `name` in capitals.

A page has exactly one root element, so the content is inside `<main>`.

The file `app.roc` next to `Page.boink` connects the page to the web platform. It is the same in all the Basics lessons, and you do not have to change it.

## Try it

- Change `"world"` to your name and save. The page updates.
- Show `{name.concat("!")}` in a paragraph.
- Delete `<main>` and read the error that boink gives you.

Next: [2. State](../02-state)
