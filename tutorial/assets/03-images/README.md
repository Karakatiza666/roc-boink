# 3. Images

There are two ways to show a picture: point an `<img>` at a file, or write the SVG in the markup.

`Page.boink` shows two files from `www/`, an SVG and a tiny PNG:

```html
<img src="logo.svg" alt="Logo" width="48" height="48">
<img src="dot.png" alt="Red dot" width="48" height="48">
```

An SVG can also be part of the page. Then its attributes can read the model, like any other attribute:

```html
<svg viewBox="0 0 100 10" width="300" height="30" role="img" aria-label="Level {level}">
	<rect width="100" height="10" fill="#ddd" />
	<rect width={level * 10} height="10" fill="currentColor" />
</svg>
```

`currentColor` means "the text color here". The "Colour" button changes the text color of `<main>`, and the bar and the heart change with it.

Put an icon that you use often in a component, such as `Icon.boink`:

```html
<script lang="roc" component>
Props : { path : Str }
</script>

<svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true">
	<path d={path} fill="currentColor" />
</svg>
```

Choose between the two ways as follows:

- Use `<img>` for a logo or a photo that always looks the same. The browser loads and caches it as a file. The content of the file cannot use the page's colors.
- Use inline `<svg>` for icons and drawings that take the text color or follow the model. The drawing is part of your app.

The address `logo.svg` is relative: the browser looks next to the page's address. That is right for this app. In an app with several pages it fails, because at `/users/42` the browser requests `/users/logo.svg`. In such an app, write `/logo.svg`. boink does not rewrite it, so if the app is served under a base such as `/docs` (lesson 5), write `/docs/logo.svg`.

## Try it

- Click "More" until the level goes back to 0.
- Change `fill="currentColor"` in `Icon.boink` to `fill="gold"`: the heart no longer follows the "Colour" button.
- Open `www/logo.svg` and change its `fill`: the page shows the new color.

Next: [4. Bundled files](../04-bundled)
