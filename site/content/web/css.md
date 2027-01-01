---
description: "Style a Boink web app with CSS: a style element in the template, CSS files in www/, the stylesheet of a component, and styles that follow the model with class: and style:."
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

A routed app answers URLs such as `/posts/7`, so write the link with a path from the root, such as `/page.css`. The rules for the page are in [Assets and index.html](/docs/web/assets).

For utility classes, see [Tailwind classes](/docs/web/tailwind).

## The stylesheet of a component

A file `Card.css` beside `Card.boink` is the stylesheet of the component. You write no import and no link. It works for a component of the app and of a [package](/docs/boink/packages).

```css Card.css
.card { border: 1px solid #ccc; border-radius: 6px; padding: 8px }
```

| Rule | Detail |
|---|---|
| When it loads | The app uses the component. A component that nothing uses adds no file |
| Order in the page | The stylesheets of packages, then those of the app's components, then your own (`www/*.css`, or the links of `www/index.html`). At equal specificity the later one wins |
| Scope | None: the rules apply to the whole page. The outer elements of the component have `data-css="boink:css/Card.css"`, so `[data-css="boink:css/Card.css"] p` limits a rule to the component |
| A component with no element of its own | A component that is only another component gets no link, and the warning `CSS UNUSED`. Put an element around it |
| `url(...)` and `@import` | The browser reads them from `_boink/`. Write the path of a `www/` file from the root: `url(/logo.png)` |
| `boink build` | Writes `_boink/Card.<hash>.css`, and `_boink/charts-Card.<hash>.css` for a package `charts` |
| [One HTML file](/docs/web/single-file) | The text is in the `<style>` of the file |
| `boink dev` | A saved stylesheet applies with no build and no reload. A new or removed file starts a build |

`routes/.../Page.css` and `Layout.css` are not stylesheets of this kind. Blitz, DVUI, macOS and phones do not use the file.
