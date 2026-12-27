---
description: "Serve CSS, images and other files from www/, write your own HTML page, or bundle a file into the program."
---

Put files that the page needs, such as stylesheets and pictures, in the directory `www/` beside `app.roc`. `boink build` copies them into the site as they are, and `boink dev` serves them.

A file's address is its path below `www/`: `www/img/dots.svg` is `img/dots.svg`. Dot files are not copied. The names `www/404.html` and `www/_boink/` are reserved.

## Stylesheets

Every `.css` file directly in `www/` is linked from the page, in name order. A file in a subdirectory is copied but not linked. `url()` in CSS starts from the directory of the CSS file.

For styles that belong to one component, see [`<style>` and CSS files](/docs/boink/css).

## Your own shell

The shell is the HTML page that starts the app. Write `www/index.html` to set the title, the language or meta tags:

```html www/index.html
<!DOCTYPE html>
<html lang="en">
<head>
	<meta charset="utf-8">
	<meta name="viewport" content="width=device-width, initial-scale=1">
	<title>My app</title>
	<link rel="stylesheet" href="app.css">
</head>
<body>
	<div id="app">Loading...</div>
</body>
</html>
```

| Rule | |
|---|---|
| It needs `</head>` and one element with `id="app"` | The app is mounted in that element, and the content of the element is removed |
| No script that starts the app | boink adds its own tags before `</head>`. Breaking a rule is the error `WEB SHELL` |
| Link your stylesheets yourself | boink adds no CSS link to your shell |
| Icon | With no icon link and no `www/favicon.ico` or `www/favicon.svg`, the site gets the Boink logo |

boink adds a [Content Security Policy](/docs/web/release#content-security-policy) unless the shell has one. So an inline `<script>` in your shell does not run. Put scripts in files.

## Bundle a file into the program

A small file that the program always needs can be part of it. Import it as a value:

```roc Files.roc
import "fruits.txt" as fruits_txt : Str
import "badge.svg" as badge_bytes : List(U8)
```

The import also works in the `<script>` of a `.boink` file, and the path starts at the directory of that file. There is then no request and nothing to wait for, but the program gets larger. Keep large pictures, sounds and data in `www/`.
