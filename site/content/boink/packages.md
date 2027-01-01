---
description: "Share .boink components, Roc modules, stylesheets and JavaScript files between apps in a Roc package, and make its release archive with boink bundle."
---

A Roc package can hold `.boink` templates. boink compiles them for the target of the app at each build, so one package serves every platform. A package can also hold Roc modules, the [stylesheets of components](/docs/web/css#the-stylesheet-of-a-component), [JavaScript components](/docs/web/javascript-components) and [JavaScript effects](/docs/web/javascript-effects). The last three are for the web only.

```
charts/
  main.roc          package [Bars] { core: "<roc-boink-core URL>", html: "<roc-boink-html URL>" }
  Bars.boink        a component
  Bars.css          its stylesheet (web)
  package.toml      optional: boink = "0.0.10"
```

## Use a package

The app names the package in its header, by a path or by the URL of a release:

```roc app.roc
charts: "../charts/main.roc",
```

A template imports the component and uses it by its tag:

<!-- not checked: needs the package charts -->

```boink
<script lang="roc">
import charts.Bars
</script>

<Bars values={[3, 5, 2]} />
```

| Rule | Detail |
|---|---|
| Files | In the root of the package, beside `main.roc`, or in directories below it that an import by path names |
| The copy | boink copies the package to `.boink/<app>/_pkg/<key>/`. `<key>` is the name in the header of the app, here `charts` |
| A URL package | boink reads it from the package cache of roc. When it is not there, boink runs `roc deps` |
| `core` | The package and the app must name the same `core`. Else the build stops with `CORE MISMATCH` |
| A newer boink | With `boink = "<version>"` in `package.toml`, an older boink gives the warning `PACKAGE BOINK` |
| A missing file | A template of the package imports `X`, and the package has no `X.boink`, `X.roc`, `X.js` or `X.ts`: the error `JS MISSING` at the import line |

## JavaScript and CSS in a package

A `.js`, `.ts` or `.css` file of a package works as a file of the app. Two packages can each have a file of one name.

| Part | In the app | In the package `charts` |
|---|---|---|
| Component file | `Bars.js` | `Bars.js` of the package |
| In the site of `boink build` | `_boink/Bars.<hash>.js` | `_boink/_pkg-charts-Bars.<hash>.js` |
| In `boink dev` | `_boink/js/Bars.js` | `_boink/js/_pkg-charts-Bars.js` |
| Effect module `Maps.js` beside `Maps.roc` | The endpoint name is `Maps.geocode` | The name in a spec and in a message is `charts/Maps.geocode` |
| npm packages | The app installs them | The app installs them too. A file of the package that imports a package that the app did not install gives `NPM DEP`, with the line to add |

## Make a release

Run `boink bundle` in the folder of the package, or `boink bundle charts` from outside it. Put the archive on a web server: its URL is the version of the package.

```sh
boink bundle --output-dir=dist charts
```

| Step | Detail |
|---|---|
| The check | `boink check` of the package, for the web target, or for `--target=NAME`. An error stops the command |
| The archive | Each `.roc`, `.boink`, `.js`, `.ts` and `.css` file and `package.toml` of the root of the package, and the files below it that an import by path names. Not `Build.roc` |
| Compiled templates | `roc bundle` needs a `.roc` file for each exposed module, so the archive also holds the compiled `Bars.roc` of `Bars.boink`. You do not write these files. Each app compiles the templates again |
| Dependencies | Name `core`, `html` and other packages by URL. `roc bundle` refuses a path out of the package |
| Output | The archive in the working folder, or in `--output-dir=DIR`. boink prints its path |

`boink bundle` in the folder of a macOS app is another command: it writes a [`.app` bundle](/docs/macos/bundle). boink makes a package archive when you give a folder or a `.roc` file with a `package` header. With no argument, it makes one when the working folder has no `app.roc` and its `main.roc` has a `package` header.
