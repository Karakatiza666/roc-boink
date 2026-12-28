---
description: "Static export writes a complete HTML file for each URL of a web app, so the text is there before the program runs."
---

A web app normally starts with an empty page. The text appears when the program has loaded. A search engine, a link preview and a user without JavaScript may see nothing.

With static export, `boink build` writes a complete HTML file for each URL. The app then starts in the browser on top of that HTML. Use it for pages that people read, such as documentation or a blog.

## Turn it on

Add `.export` in `Build.roc`, beside `app.roc`:

```roc Build.roc
build : Build
build = Build.{ web: Web.site("dist").base("/docs").export({ origin: "https://me.github.io" }) }
```

The app's code does not change, and you do not mark anything as static. `.base` is the path that the site is served under. `origin` is optional: the scheme and the host of the site, with no path and no `/` at its end.

The repository has a complete example, [examples/export](https://github.com/Karakatiza666/roc-boink/tree/master/examples/export): a small documentation site with Markdown pages, a menu and a live button in the middle of a text. Copy it to start a site of your own. Its headers name files of the repository, and it uses the markdown plugin, which is not in the releases. So without changes, it builds only with a checkout of roc-boink.

## Which pages get a file

Every route without a parameter gets a file. A page with a parameter, such as `routes/docs/[slug]/`, lists its values as `pages` in its script:

<!-- not checked: a page of routes/, which a single file cannot show -->
```boink routes/docs/[slug]/Page.boink
<script lang="roc">
Model : {}

init : { slug : Str } -> Model
init = |_| {}

pages : List({ slug : Str })
pages = [{ slug: "start" }, { slug: "writing" }]
</script>

<article>
	<boink:title>Docs: {params.slug}</boink:title>
	<boink:head><meta name="description" content="About {params.slug}." /></boink:head>
	<h1>{params.slug}</h1>
</article>
```

Each record has the parameters of the page. The list is usually made from your own data, such as the list of documents that also draws the menu.

| URL | What is written | Status on a host |
|---|---|---|
| A static route, or a value in `pages` | `docs/start.html` and `docs/start/index.html`, with the text | 200 |
| A value that is not in `pages` | No file. `404.html` answers, and the app shows the not-found page | 404 |
| A page with a parameter and no `pages` | No file. A host with rewrites serves the empty page of the app | 200 with a rewrite, else 404 |
| A page whose `guard` redirects | The empty page, so nothing of the guarded page is in the file | 200 |

`404.html` contains the rendered not-found page when every page with a parameter has `pages`. Otherwise it is the empty page of the app. An app with no `routes/` has one page, `index.html`.

boink reserves the name `pages` in a page, also without export. In a page with no parameter it gives the warning `ROUTE PAGES`.

## What is in a file

A page is rendered as a server renders it: `init`, then one render. Effects do nothing. A load or an `{#await}` shows its pending part, and `<boink:effect>` and `<boink:every>` do not run. Stored values, the time and the window size are not known, so the file has the first state. When the app starts, it corrects what differs, and the user may see the change. A page that crashes stops the build.

The `<head>` of each file has the page's [`<boink:title>`](/docs/boink/boink-title) and the `<meta>` and `<link>` elements of its [`<boink:head>`](/docs/boink/boink-head). With `origin`, each page also has a canonical link, and the site has `sitemap.xml` with one line for each rendered page. A canonical link or a `www/sitemap.xml` of your own replaces the generated one.

## What stays out of the program

The file has the text, so the program does not have to contain text that can never change. boink finds such parts by itself. boink leaves out an element's content that is the same in the file and in every browser at that URL, whatever the user does.

The content stays in the program when, for example:

- it reads state, a load, or a name that boink does not know, or a block on state is around it (`{#if open}`)
- it has a handler, `bind:`, a transition or an effect
- it is a form control or a custom element, or is inside an element with a transition or `bind:`
- its page or a layout above it has a `guard`
- in a routed app, `app.roc` does not show `Routes.view` as its whole view
- it is shorter than 64 bytes

When boink is not sure, the content stays. This costs some bytes, but the page never shows old text. A live component in a long article keeps its own paragraph in the program, not the article.

The build summary reports how much text is in the program:

```sh
boink build app.roc
# site: dist/ (4 pages rendered, 404.html, sitemap.xml)
# wasm: 96 kB gzip; 1 kB of 5 kB of text is in it
```

To see why an element is live, run `boink explain --export --app=app.roc routes/Page.boink` in the directory of the app. It shows `html` or `live` with a reason for each element.

## Follow a link

A link to another page first fetches the HTML file of that page. The old page stays on screen, and the element with `id="app"` has `aria-busy`, which your CSS can show. Then the URL changes, the new text and head tags come from the file, and the app gets the new route.

The app keeps running: the state of a layout that stays is kept, and the state of the page starts again. The router keeps the last 20 pages, so Back and Forward need no network. When a file cannot be used, for example after a new deploy, the browser loads the page.

A `<script>` element in static text does not run after a link (warning `STATIC SCRIPT`). Use a [JavaScript component](/docs/boink/javascript-components), or put the script in `www/index.html`.

## While you develop

[`boink dev`](/docs/web/dev-mode) serves the pages as a host does, with real 404 answers. An edit of static text reaches the open page with no build, and the app keeps its state. A change of code or of live markup builds the app and loads the page again.

If the code is the same as in the last build, `boink build` does not run `roc`. It only writes the site again. `boink build --no-cache` runs it.

## Limits

| Limit | What to do |
|---|---|
| `boink build` exports only on x86_64 Linux (error `EXPORT HOST`) | Build the site there, for example in CI |
| Export does not work with `Web.single` or `.urls(Hash)` (error `EXPORT SITE`) | Use `Web.site` with path URLs |
| Export was tested with a local server and Chromium, not on a real GitHub Pages host | Check your site after the first deploy |

To publish the site, see [Deploying routes](/docs/web/deploy#github-pages).
