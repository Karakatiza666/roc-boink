---
description: "Serve CSS, images and other files from www/, use files of npm packages, write your own HTML page, or bundle a file into the program."
---

Put files that the page needs, such as stylesheets and pictures, in the directory `www/` beside `app.roc`. `boink build` copies them into the site as they are, and `boink dev` serves them.

A file's address is its path below `www/`: `www/img/dots.svg` is `img/dots.svg`. Dot files are not copied. The names `www/404.html` and `www/_boink/` are reserved.

## Stylesheets

Every `.css` file directly in `www/` is linked from the page, in name order. A file in a subdirectory is copied but not linked. `url()` in CSS starts from the directory of the CSS file.

For styles that belong to one component, see [`<style>` and CSS files](/docs/web/css).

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

## Files of npm packages

A picture, a font or a stylesheet of an npm package needs no copy in `www/`. Install the package beside `app.roc`, or name it in [`Build.roc`](#packages-from-buildroc):

```sh
cd src    # the directory of app.roc
npm install @acme/icons
```

Then write the path of the file in the template:

```html Page.boink
<img src="node_modules/@acme/icons/sun.svg" alt="">
```

boink copies the file into the site and writes its address in place of the path. The path starts at the directory of the file that contains it, so in `routes/about/Page.boink` it is `../../node_modules/@acme/icons/sun.svg`.

| Where | What can name a file |
|---|---|
| A template or a Markdown page | `src`, `href`, `poster` and `srcset`. In `{...}`, each string that is a whole path |
| `www/index.html` | The same attributes |
| A `.css` file in `www/` | `url()` and `@import` |

Link a stylesheet of a package in your own shell. Its fonts and pictures come with it:

```html www/index.html
<link rel="stylesheet" href="../node_modules/@fontsource/inter/index.css">
```

- Write the whole path in one string. A path that the program puts together, such as `node_modules/@acme/icons/{name}.svg`, is the error `NPM PATH`.
- A file that is not there is the error `NPM FILE`. The message names a file with a similar name.
- The licenses of the packages are in `npm-licenses.txt` in the site.
- JavaScript of a package belongs in a [component file](/docs/web/javascript-components).

## Packages from Build.roc

An app without a `package.json` names its npm packages in `Build.roc`, and boink installs them. This needs boink 0.0.10 or later. An older boink installs nothing and does not say it.

```roc Build.roc
build : Build
build = Build.{
	npm: Pnpm([
		{ name: "uplot", version: "1.6.32" },
		{ name: "@fontsource/inter", version: "5.2.8" },
	]),
}
```

The tag is the program that installs, and it must be on `PATH`:

| Tag | Oldest version | Lock file |
|---|---|---|
| `Npm` | npm 11.10.0 | `package-lock.json` |
| `Pnpm` | pnpm 10.16.0 | `pnpm-lock.yaml` |
| `Yarn` | Yarn 4.10.0 | `yarn.lock` |
| `Bun` | bun 1.3.0 | `bun.lock` |

The packages are in `.boink/node_modules/`, so a path starts with that: `.boink/node_modules/@acme/icons/sun.svg`. A component file imports a package by its name, and boink then installs esbuild too.

Commit the lock file that boink writes beside `Build.roc`. With it, each machine gets the same packages, and an archive that has changed is an error. In CI, use `boink build --locked`, which stops when the lock file does not fit.

- A version is exact, such as `1.6.32`. boink takes no version that is younger than 2 days, unless it is in the lock file.
- No install script of a package runs.
- The registry and its login come from the settings in your home directory, such as `~/.npmrc`. Settings beside the app do not count.
- When nothing has changed, boink starts no program and uses no network.

| Message | Cause | What to do |
|---|---|---|
| `NPM ENTRY` | A wrong name, a version that is not exact, or a package two times | Correct `npm` |
| `NPM LOCK` | `--locked`, and the lock file is not there or does not fit | Run `boink check` without `--locked` and commit the lock file |
| `NPM TOOL` | The program is not on `PATH`, or it is too old | Install it, or name another one |
| `NPM INSTALL` | The program could not install | Read its lines in the message |
| `NPM OWN` | There is a `package.json` beside `Build.roc` | Install the packages there, and remove `npm` |
| `NPM LEFT` (warning) | The lock file of another program is still there | Delete it |
| `NPM MISSING` (warning, in the editor) | The package is not installed yet | Run `boink check` |

## Bundle a file into the program

A small file that the program always needs can be part of it. Import it as a value:

```roc Files.roc
import "fruits.txt" as fruits_txt : Str
import "badge.svg" as badge_bytes : List(U8)
```

The import also works in the `<script>` of a `.boink` file, and the path starts at the directory of that file. There is then no request and nothing to wait for, but the program gets larger. Keep large pictures, sounds and data in `www/`.
