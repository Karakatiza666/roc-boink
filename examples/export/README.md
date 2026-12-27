# examples/export

A small documentation site as static export: `boink build` writes an HTML file for each page, with its text, and the app starts in the browser on top of it. Copy the directory to start a site of your own. It is served under the base `/export` (`Build.roc`). The GUIDE [Static export](../../docs/GUIDE.md#static-export) has the rules, the recipe [A site on GitHub Pages](../../docs/RECIPES.md#a-site-on-github-pages) has the deploy steps.

| Path | What it shows |
|---|---|
| `Build.roc` | `.export({ origin })`, the base path, the markdown plugin with `folder` and `link` |
| `routes/Layout.boink` | The menu, and a live part (a button for large text) that keeps its state when a link opens another page |
| `routes/docs/[slug]/` | `pages`, `<boink:title>`, a description in `<boink:head>`, the menu of the documents |
| `content/` | The text of the pages, in Markdown |
| `content/live.md`, `Clicker.boink` | A live component in the middle of a text |
| `routes/[...path]/` | The not-found page, which `404.html` shows |
| `Nav.roc` | The list of the documents |

To add a page: add `content/name.md`, a row in `Nav.roc`, and a `{:case "name"}` with the import in `routes/docs/[slug]/Page.boink`.

## Run

Static export runs on x86_64 Linux only in this version.

```sh
boink dev examples/export/app.roc       # http://127.0.0.1:8788/export/
boink build examples/export/app.roc     # the site in examples/export/dist/
```

Replace `https://example.com` in `Build.roc` with the address of your host, or remove `origin`. The paths in the headers of `app.roc` and `Build.roc` name this repository. A copy outside it names the bundles of a release that has static export. The markdown plugin is not in the releases, so this example as it is builds only with a checkout of this repository.

`README.md` is beside `app.roc`, so the markdown plugin makes a component `README` of it too. Nothing uses it.

## Tests

| Command | What it checks |
|---|---|
| `boink test examples/export/app.roc` | The routes, the text of a page, the two buttons |
| `scripts/static-dom.sh "$(command -v roc)" example` | Each exported page in Chromium against a build with all content in the wasm: the same DOM, after clicks and links too; the static text is not in the wasm |
