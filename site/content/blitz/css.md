---
description: "Style a Blitz app with CSS: a style element in the template, styles that follow the model, and the CSS that a window does not have."
---

You style a Blitz window with CSS, as you style a web page. Flexbox, margins, fonts and colors work as they do in a browser. Write the rules in a `<style>` element, and let the model choose classes and values.

## A style element

Put `<style>` inside the root element of the template. Its text is CSS as it is, so a `{` in it does not start a hole, `{expr}`.

```boink Badge.boink
<script lang="roc">
import core.Ctx

Model : { hot : Bool, size : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { hot: Bool.False, size: 24 }
</script>

<main>
	<style>
		main { font-family: sans-serif; margin: 16px; }
		.badge { padding: 0.3em 0.8em; border-radius: 1em; background: #dde; }
		.badge.hot { background: #e53; color: white; }
	</style>

	<p class="badge" class:hot={hot} style:font-size={"${size.to_str()}px"}>
		{if hot "Hot" else "Cool"}
	</p>
	<button onclick={|_| hot = !hot}>Toggle</button>
	<button onclick={|_| size = size + 4}>Bigger</button>
</main>
```

The rules are not limited to the template that contains them. They apply to the whole window while the `<style>` element is mounted. Each [window](/docs/blitz/html-css#several-windows) is a document of its own, so put the styles that a window needs inside it.

## Styles from the model

| Write | Result |
|---|---|
| `class:hot={hot}` | The element has the class `hot` while `hot` is true. See [`class:`](/docs/boink/class) |
| `style:color={c}` | Sets one CSS property. The value is a Roc expression. See [`style:`](/docs/boink/style) |
| `style:--gap={v}` | Sets a custom property, which your rules read with `var(--gap)` |

[Transitions](/docs/boink/transition) and CSS animations work too.

## Files

A window downloads nothing, so a `<link>` to a stylesheet and a `url()` to a file have no effect. Compile [images and fonts](/docs/blitz/html-css#images-and-fonts) into the program.

A view written in Roc can also compile a CSS file in and put its text into a `<style>` element. The example `examples/blitz/todos_l3` in the repository does this with the output of Tailwind.

## What is not there

| CSS | In a Blitz window |
|---|---|
| `filter`, `backdrop-filter`, `column-count`, `writing-mode` | No effect |
| `text-overflow: ellipsis`, `-webkit-line-clamp` | The text is cut with no dots, or not cut |
