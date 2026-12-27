# 14. Styles

Style a Boink page with CSS, as you style any page. Boink adds two shortcuts for styles that depend on the model.

```html
<main>
	<style>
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

A `<style>` element works as it does in HTML. Put it inside your root element, because the page has one root.

`class:hot={hot}` adds the class `hot` while the field `hot` is true. You can use it together with the plain `class="badge"`.

`style:font-size={"${size.to_str()}px"}` sets a single CSS property from the model. The value is always a Roc expression in braces, here a string with the unit, so build the whole string inside the braces. Do not write `"{size}px"` in quotes.

Use `class:` when the style comes from a stylesheet, and `style:` when the value is a number or color that the model computes.

You can also put the rules in a separate `.css` file: [Assets, 2. Your own shell](../../assets/02-shell).

## Try it

- Add a field `color : Str` and a text input bound to it, then use `style:color={color}`.
- Add a third class, `big`, that applies when `size > 40`.

Next: [15. Testing](../15-testing)
