---
description: "Style a Boink web app with CSS: a style element in the template, CSS files in www/, and styles that follow the model with class: and style:."
---

You style a Boink page with CSS, as you style any web page. Write rules in a `<style>` element or in a `.css` file, and let the model choose classes and values.

## A style element

Put `<style>` inside the root element of the template. Its text goes to the browser as it is, so a `{` in it is CSS and does not start a hole, `{expr}`.

```boink Badge.boink
<script lang="roc">
import core.Ctx

Model : { hot : Bool, size : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { hot: Bool.False, size: 24 }
</script>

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

The rules are not limited to the template that contains them. They apply to the whole page while the `<style>` element is mounted. Choose class names that are unique on the page.

## Styles from the model

| Write | Result |
|---|---|
| `class:hot={hot}` | The element has the class `hot` while `hot` is true. You can also give the element a plain `class="badge"` |
| `style:color={c}` | Sets one CSS property. The value is a Roc expression |
| `style:--gap={v}` | Sets a custom property, which your rules read with `var(--gap)` |

A unit is part of the value, so build the whole string, as in `style:font-size={"${size.to_str()}px"}`. See [`class:`](/docs/boink/class) and [`style:`](/docs/boink/style).

Use `class:` when the style is in a stylesheet, and `style:` when the model computes a number or a color.

## CSS files

Put a stylesheet in the `www/` directory of the app. `boink build` copies everything in `www/` to the site.

| Your app has | What loads the file |
|---|---|
| No `www/index.html` | boink writes the page and links each top-level `www/*.css` |
| Its own `www/index.html` | Only the `<link rel="stylesheet">` tags that you write |

> [!NOTE]
> With your own `www/index.html`, a stylesheet that you do not link is not used.

```html www/index.html
<head>
	<meta charset="utf-8">
	<title>Notes</title>
	<link rel="stylesheet" href="page.css">
</head>
<body>
	<div id="app"></div>
</body>
```

A routed app answers URLs such as `/posts/7`, so write the link with a path from the root, such as `/page.css`. The rules for the page are in [Assets and your own shell](/docs/web/assets).

## Other platforms

A `<style>` element is HTML, so this page is about the web. A Blitz window also draws HTML and CSS. See [HTML and CSS in a window](/docs/blitz/html-css). DVUI has its own [styling](/docs/dvui/styling).

For utility classes, see [Tailwind classes](/docs/boink/tailwind).
