---
description: "Write Boink markup: elements, text holes, attributes, white space and the compiler errors for them."
---

The markup of a `.boink` file is the part after the script. It is HTML, with Roc expressions in braces.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { name : Str, stars : U64, url : Str, busy : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "Ada", stars: 3, url: "/docs", busy: Bool.False }
</script>

<main>
	<!-- A comment is left out of the page. -->
	<h1>Hello, {name}</h1>
	<p>{stars} stars, {stars * 10} points, {if stars > 2 "good" else "so far"}</p>
	<a href={url} title="About {name}">Read more</a>
	<button disabled={busy}>Save</button>
</main>
```

## One root

The markup has one root: one element, or one [block](/docs/boink/if). Two elements side by side are the error `ONE ROOT`. Wrap them in an element. This rule also applies to components.

## Text

A hole, `{expr}`, shows a value. The expression is Roc, and its value needs a `to_str` method: a `Str` or a number. A `Bool`, a list or a record has none, so Roc reports a `missing method`. Say what to show instead, for example `{if busy "Busy" else "Ready"}` or `{rows.len()}`.

Text is always escaped. A value from the model cannot add elements to the page, and there is no tag that inserts raw HTML. `{@html ...}` is the error `UNKNOWN TAG`.

`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&nbsp;` and numeric entities work. Write a literal opening brace as `{"{"}`.

## Attributes

| Form | Meaning |
|---|---|
| `title="Hello"` or `title=hello` | Fixed text |
| `title={name}` | The value of an expression |
| `title="About {name}"` | Text with values in it |
| `hidden` | A boolean attribute that is on |
| `disabled={busy}` | A boolean attribute that follows a `Bool` |

The attributes that take a `Bool` are `checked`, `disabled`, `selected`, `hidden`, `readonly`, `required`, `multiple`, `autofocus`, `open`, `novalidate` and `inert`. So do `aria-busy`, `aria-disabled`, `aria-expanded`, `aria-invalid`, `aria-pressed` and `aria-required`. Other attributes, also `aria-hidden`, need a value with `to_str`.

An attribute has a name and a value. There is no spread (`{...props}`), no shorthand (`{title}`) and no computed name. Each of these is the error `ATTRIBUTE NAME`.

A link to a `javascript:` URL is refused. If you write it in the template, it is the error `SCRIPT URL`. If it comes from the model, the attribute is left out of the page.

Some attributes have a meaning of their own: [`bind:`](/docs/boink/bind), [`class:`](/docs/boink/class), [`style:`](/docs/boink/style), the [`on` events](/docs/boink/events) and the [animations](/docs/boink/transition). `class:` is for the web, Blitz and DVUI, and `style:` for the web and Blitz.

## Elements and white space

Close each element, as `</p>` or `<div />`. Void elements such as `<input>`, `<br>` and `<img>` need no closing tag. A wrong closing tag is the error `TAG MISMATCH`.

White space that has a line break, at the start or end of a text, is layout and is removed. Other runs of white space become one space. `<pre>` and `<textarea>` keep everything.

## Other platforms

The braces, blocks and one-root rule are the same everywhere. The element names differ. A window of [DVUI](/docs/dvui/templates), [macOS](/docs/macos/templates) or a [phone](/docs/mobile/elements) has its own elements and attributes. On the web, the compiler accepts any element name.
