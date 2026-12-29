# Static export, and how the exported pages load

Status: built (E1 to E10), 2026-12-27. The design was written on master `9931ae66`; where the code turned out otherwise, the text below is corrected and says so. The user text is in [GUIDE](../GUIDE.md#static-export). The owner chose page loading (c) of section 5 and asked for a design with no mark for static content. This version has none. Labels: **[measured]** run in a probe, **[source]** read in the named file, **[assumed]** not checked. A probe is a trial outside the repository: its compiler pass is a prototype, and its runtime changes are patches of the built files. The probes used the released boink 0.0.9 and Roc nightly 2026-12-16 on a shared, busy machine, so times show the order of size only (section 10).

## 1. The problem

A web app of Boink is one wasm file. `boink build` writes the same empty page for each static route, and no page for a route with a parameter. The text appears only after the wasm has loaded and run. For a documentation site that is wrong in two ways:

1. Search engines, link previews and readers without JavaScript see an empty page.
2. All text of all pages is in the wasm: 714 kB (gzip) for 166 pages, and more with each page added.

The answer is one line in `Build.roc`: `.export({})`. Then:

- `boink build` writes a complete HTML file for each URL.
- boink finds by itself the parts of a page that no user action can change, and leaves their content out of the wasm. It is in the HTML already.
- Everything else is live, as today. A page may have a live component anywhere, also in the middle of an article. The author marks nothing.

## 2. Proposed API

| New | Where | Meaning |
|---|---|---|
| `Web.export({ origin ?: Str })` | `Build.roc` | `boink build` renders each page into its file. `origin` (`"https://me.github.io"`) also gives canonical links and `sitemap.xml` |
| `pages : List(Params)` | The `<script>` of a `Page.boink` with a parameter | The parameter values to export. A new name that boink knows, beside `init`, `guard` and `screen` |
| `<boink:head>...</boink:head>` | Any template | `<meta>` and `<link>` elements for the `<head>` of the HTML |

No new command: `boink build` exports, and `boink dev` serves the same HTML. An app without `.export` gets the same generated modules. Its JavaScript is not the same: the runtime and the router have code for exported pages, about 401 bytes (gzip) more for a routed app (as built; the design said "byte for byte").

## 3. A complete example

```
site/
  app.roc                    as `boink new --routes` writes it
  Build.roc
  Intro.md  Loads.md ...     the documents, through the markdown plugin
  Docs.boink                 shows the document of a slug
  Counter.boink              a live component
  Nav.roc                    the list for the sidebar, and the slugs
  routes/
    Layout.boink             header, menus, theme button, discs
    Page.boink               /
    docs/[slug]/Page.boink   /docs/intro ...
    [...path]/Page.boink     the not-found page
  www/
    index.html               the outer page (optional): language, theme script, CSS
    theme.js  viewer.js  app.css
```

`Build.roc` (the header lines are as today):

```roc
build : Build
build = Build.{
	web: Web.site("dist").base("/roc-boink").export({ origin: "https://karakatiza666.github.io" }),
	plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })],
}
```

`routes/docs/[slug]/Page.boink`:

```
<script lang="roc">
import Docs
import Nav

Model : { n : U64 }

init : { slug : Str } -> Model
init = |_| { n: 0 }

pages : List({ slug : Str })
pages = Nav.docs.map(|d| { slug: d.slug })
</script>

<div class="docs">
	<boink:title>{Nav.title(params.slug)}</boink:title>
	<boink:head><meta name="description" content={Nav.description(params.slug)} /></boink:head>
	<nav>
		{#each Nav.docs as d (d.slug)}
			<a href={Route.href(DocsSlug({ slug: d.slug }))} class:here={d.slug == params.slug}>{d.title}</a>
		{/each}
	</nav>
	<div class="text"><Docs slug={params.slug} bind:n={n} /></div>
</div>
```

`Docs.boink`, which a small script can write from the list of `.md` files:

```
<script lang="roc" component>
import Intro
import Loads

Props : { slug : Str }
Binds : { n : U64 }
</script>

{#match slug}
	{:case "intro"}<Intro />
	{:case "loads"}<Loads bind:n={n} />
	{:case _}<p>No such page</p>
{/match}
```

`Loads.md`, a document with a live component in the middle. This is today's syntax (RECIPES "A page with state"):

```markdown
<script lang="roc" component>
Binds : { n : U64 }
</script>

# Loads

A long text about loads.

Try it: <Counter label="Clicks" bind:n={n} /> and read on.

More text, tables and code.
```

What becomes of it:

| Part | In the wasm? |
|---|---|
| The header of the layout, with its menus | Yes |
| The sidebar, all of `Intro.md` | No |
| `Loads.md`: the other paragraphs, the tables, the code | No. Their empty elements stay, so that the live part has its place. Very short ones, such as the heading, stay whole (rule 8) |
| `Loads.md`: the paragraph with the `Counter` | Yes, with its few words |
| Titles, descriptions, `Nav.docs` | No |

`boink build app.roc` says (the numbers are an example):

```
site: dist/ (168 pages rendered, 404.html, sitemap.xml)
wasm: 82 kB gzip; 1 kB of 602 kB of text is in it
```

Pages without state need no `Model`, `init` or `bind:`. A site may also use one route directory for each document (`routes/docs/intro/Page.boink`). It then needs no `pages`, and links are checked by type, but the router's own code grows with each directory.

## 4. Behaviour

### 4.1 What is written

| URL | Files | Content |
|---|---|---|
| `/` | `index.html` | Rendered |
| `/docs/intro` | `docs/intro.html` and `docs/intro/index.html` | Rendered. Two files as for static routes today, so hosts of both kinds find it |
| A URL with no file | `404.html` | When each route with a parameter has `pages`: the rendered not-found page. Else the empty shell, because the app may know the URL |
| A URL of a route with no `pages` | `_boink_shell/index.html` | The empty shell; the host configs rewrite those URLs to it (as built: `/` has a page of its own) |
| `/sitemap.xml` | with `origin` only | One line for each rendered page, without the not-found page |
| Assets, `_boink/`, host configs | as today | A route whose `pages` is given gets no rewrite rule: an unknown value is a real 404 |

- **Trailing slash:** links have none, as `Route.href` writes them. With `origin` each page has `<link rel="canonical">` without the slash.
- **Base path:** `Web.base`, as today. Links in Markdown need the base too; the plugin's `link` option adds it.
- **The app's flags:** an exported page has no `boink-flags` element. The boot reads the URL and hydrates when `#app` is not empty. So `?q=1#part` works on a static file [measured].
- **An app with no `routes/`:** one page, `index.html`.

### 4.2 What happens to each feature at export

The rules are those of a server render (RECIPES recipe 3): the first model, then one render.

| Feature | At export | In the browser |
|---|---|---|
| `init`, `init!` | Runs. Its effects do nothing | Runs again, on the same URL |
| `{#await}`, loads | The pending part | The task starts after hydration |
| `<boink:effect>`, `<boink:every>`, ports | Do not run | Run |
| `guard` that gives `Redirect` | The file is the empty shell, not the hidden page. The summary has a note | The router redirects |
| `Stored` values, the time, the window size | Not known: the page has the first state | Hydration repairs what differs, which can flash |
| A crash | The build fails with the URL | |

### 4.3 What boink leaves out of the wasm

**An element loses its content in the wasm when the content is the same in the exported file and in every browser at that URL, whatever the user does.** The element itself stays, with its attributes and handlers. The largest such elements are taken. Precisely, all of this must hold:

| # | Rule | If not |
|---|---|---|
| 1 | **The content reads only** `params`, `route`, constants and functions of the script, imported modules, and names of blocks and props whose value is static by the same rule | Live |
| 2 | **The content has no** handler, `bind:`, `transition:`, `in:`, `out:`, `animate:`, effect, port, load, `{#await}`, lazy list or `{@render}` of a value. The components in it are read too, with the props of that use | Live |
| 3 | **The place is in the HTML whatever the state is:** no block around it depends on state. `{#match params.slug}` is fine, `{#if open}` is not | Live: the HTML does not have the content |
| 4 | **The URL has an HTML file.** A page with a parameter and no `pages`, or a page with a `guard`, stays live as a whole, and so do the layouts above it | Live |
| 5 | On the not-found page, `params` and `route` count as state: its URL is not known at export. In the layouts above it too, except in `route == X` where `X` is written as the route of another page. That is false for each unknown URL, so menus and sidebars with an active link stay static | Live |
| 6 | The element is not a form control or a custom element that stays live, and is not inside an element with a transition or `bind:`. These look at their children at the moment they mount | Live |
| 7 | A component in a mixed page is compiled once. Its own content goes only when rules 1 to 3 hold at every use of it | Live |
| 8 | The content is at least 64 bytes of text and tags | Live: a mark costs as much |

**When boink is not sure, the part is live.** A name it does not know, a component of another package, a snippet: live. A wrong "live" costs bytes. A wrong "static" would show old content, so there is no rule that guesses.

Why this can be decided without types: a function of Roc whose name has no `!` is pure. With the same arguments it gives the same value at export and in the browser, and the model reaches it only as an argument. So the free names of each expression decide, and boink already scans them (`lex.freeUses` [source]).

`<boink:title>` goes out of the wasm when every title of the app is static. If one is live, all stay, so that "the last one shows" still works. `<boink:head>` is never in the wasm.

### 4.4 A small edit cannot move a page into the wasm

This was the reason to ask for a mark in the first version. It does not hold, because the decision is for each element and not for a page. A live component in an article moves its own paragraph, not the article:

| 166 documents | Wasm, gzip [measured] |
|---|---|
| All static | 75 kB |
| One with a live component | 78 kB |
| Three, with three live components each | 82 kB |
| Twenty, with one each | 93 kB. As text in the wasm these twenty would add about 140 kB [assumed from 714 kB for all] |

The first live component adds its own code, about 3 kB. After that a document costs about 0.8 kB.

Text can still get into the wasm in bulk in a few ways: an article inside `{#if open}` or `{#await}`, a page without `pages`, a guard. The build says so.

### 4.5 How the author sees it

The summary always has the `wasm:` line. A file with more than 4 kB of text in the wasm gets a line with the first reason and its place:

```
wasm: 121 kB gzip; 43 kB of 602 kB of text is in it
  38 kB  routes/blog/Page.boink     the <article> at 14:2 is in `{#if open}` (12:1)
   4 kB  routes/users/[id=U64]/     no `pages`, so there is no HTML file for it
```

`boink explain routes/blog/Page.boink` has a row for each part: `html` with its size, or `live` with the reason and place. The language server can show the same on hover later. There is no option to require a result. A project that wants a limit can check the size of the file in CI.

### 4.6 Where nothing changes

| | Content |
|---|---|
| No `.export` | As today (but see section 2 on the JavaScript). A server render too: the client's build cannot know that a server sends the content |
| `boink check`, `boink test`, specs on `TestHost` | The whole template |
| `boink dev` with `.export` | As the release: the same parts come from the HTML, so a fault shows while you write |

### 4.7 Head tags

- `<boink:head>` takes `<meta>` and `<link>`, with holes in the attribute values.
- The last one wins for the same `name`, `property` or `rel="canonical"`. A layout can give a default and a page its own.
- It is in the HTML only. Crawlers and link previews read the HTML. After a click on a link the router copies the tags and the title of the new page.
- **The theme before the first paint** goes in `www/index.html` as `<script src="/roc-boink/theme.js"></script>` in the `<head>`. This works today. To save that request, boink could allow an inline script of the app's own shell by adding its hash to the policy (question 5).

## 5. Page loading

### 5.1 The four ways

| | (a) Whole app hydrated | (b) Static article, live header, full page loads | (c) As (b), and links swap the article | (d) One wasm for each route |
|---|---|---|---|---|
| First visit, gzip | 759 kB [measured] | 117 kB [measured] | 117 kB [measured], and about 0.8 kB for each page with live parts | about 110 kB and that page's text [assumed] |
| Grows with the number of pages | Yes | No [measured: the same wasm hash with 0 and 166 documents] | No | No |
| A later page | 0 kB | Its HTML, 5 kB, while the other files are cached | Its HTML, 5 to 7 kB | Its HTML and its own wasm, 65 kB or more [assumed] |
| Header works after, first visit, slow phone | **4.2 s** [measured] | **1.2 s** [measured] | 1.2 s [measured] | about as (b) [assumed] |
| the same, fast line | 0.44 s | 0.20 s | 0.20 s | |
| New article shown after a click, slow | 0.04 s | 0.26 s, header works again at 0.33 s | 0.26 s, header never stops | as (b) |
| the same, fast line | 0.01 s | 0.07 s | 0.06 s | |
| What the reader sees on a click | At once | The browser's page load: the page is drawn again | The old page stays until the new article replaces it | as (b) |
| Menus, disc positions, search text | Stay | Start again | **Stay** [measured] | Start again |
| Without JavaScript | Text and links work | Text and links work [measured] | Text and links work [measured] | Text and links work |
| Work in Boink | Export only | Export, and finding the static parts | As (b), and about 50 lines in `router.js` | A splitter that Roc does not have: one wasm holds all code [source] |

"Slow" is 1.6 Mbit/s, 150 ms delay and a 4 times slower processor; "fast" is 20 Mbit/s and 40 ms. Medians of 5 in Chromium against a local server with gzip and `max-age=600`. In all four the text shows at once, because it is in the HTML (0.3 to 0.5 s slow; the probe of (b) and (c) had a stylesheet and that of (a) had none, so do not compare these two numbers).

**The browser cache.** The wasm file has a hash in its name and is the same for all pages. In (b) the browser takes it from the cache but must still start it and hydrate on each page. GitHub Pages gives each file 10 minutes; after that a full load asks the server again for each file, which costs about one round trip and no download [assumed]. (c) does not ask, because the app keeps running.

### 5.2 The choice: (c)

- The first visit is 6 times smaller than (a) and stays so as the site grows.
- (c) is not much faster than (b) on a click. Its gain is that the header lives on: no reset of menus, discs or search, and no redraw.
- (c) contains (b). Each page is a complete file. When a swap is not possible, the router makes a normal page load.

**Moving later is cheap.** From (c) to (b): give links `rel="external"`, which the router leaves to the browser today. From (c) to (a): build with every part live, one switch in the compiler. URLs and files stay the same. (d) could come later behind the same source files if Roc ever splits a wasm.

### 5.3 What the browser does

First visit to `/docs/intro`:

1. It gets `docs/intro.html` and draws it: header, sidebar, article. All links work.
2. It gets `runtime.js` and the wasm (about 105 kB). They wait for nothing on the page.
3. The app starts and takes over the header that is already there. Now the menu buttons work. Nothing moves on the screen.

A click on `/docs/loads`:

1. The router fetches `docs/loads.html`. The old page stays. `#app` has `aria-busy="true"`, for a loading style in CSS.
2. When it is there, in one step: the URL changes; the app gets the new route and makes the live parts and the empty static elements; the router fills those from the fetched file; the title and head tags change; the page scrolls to the top or to the `#part`.
3. The header is the same running app. The `Counter` in the new article works at once.

Back and Forward do the same. The router keeps the last 20 pages, so they need no network, and the scroll position returns [measured, with no limit on the number of pages].

### 5.4 When a swap is not possible

The router makes a normal page load when the fetch fails, the answer is not 200, the new page names another wasm file (the site was deployed again in between), or its static parts do not match those of the app in number and tags. After such a load it does not load again: it reports the fault in the console. So a link to a missing page shows the host's `404.html` [measured]. When the reader clicks a second link before the first page is there, the second wins.

## 6. Live parts in a page

A live part is a normal component, with normal props and binds. All live parts of the site are one app: one wasm, one model. A button in the header and a counter in an article can use the same field.

| In a document | What the author does |
|---|---|
| A Boink component | Writes it, `<Counter bind:n={n} />`, in the text, in a list item or between blocks. As today, a component has no state of its own: the state is a field of the page's `Model` and comes down with `bind:` |
| A component with no behaviour (`<Note>`) | Writes it. It costs nothing in the wasm, unless its content is live |
| A custom element (`<code-pane>`, the CodeMirror viewer) | Writes it. A script in `www/` defines it. The plain `<pre>` in it is what a reader without JavaScript sees. It starts by itself after a click |

The state of a page starts again when the page opens, as for every route today.

Two limits:

- A `<script>` element inside static content does not run after a click. Use a custom element, or a script in the shell.
- Another script may change static content freely, because hydration leaves it alone. A click to another page replaces it.

## 7. Internals

### 7.1 Two builds of one app

| | For the browser | For the export |
|---|---|---|
| Target | wasm32, release flavor | x64musl, a new `export` flavor of the web platform |
| A static part | The element with `data-boink-static` and no children | The same mark, with the content |
| Static titles, `<boink:head>` | Nothing | Given apart from the body, so that the body has exactly the nodes that the browser's view has |
| Result | `app.<hash>.wasm` | A small program that boink asks for pages |

`platforms/web/export.roc` takes the same `main : App(Model)` and exposes the same modules (`Task`, `WebSocket`), so an app needs no change; `platforms/spec` already runs web apps natively in this way [source]. Its host is the host of the plugin platform: one line in, one line out, a crash becomes a reply [source: `platforms/plugin/host/main.zig`]. As with plugins, that host exists for each target of `zig/boink/src/roc_target.zig` (step P11 of [plugin-hosts-design](plugin-hosts-design.md); at first x86_64 Linux only).

boink writes one more optional field into its copy of `app.roc`, as `boink dev` does with `dev`: `export: Routes.export`. As built, core `App.export` is `{ pages, moved }`: `pages : {} -> List({ url, page, value, opens })` lists the URLs (static routes, and `Route.href` of each value of `pages`), and `moved : model -> Str` is where a guard sends the app, `""` when the page shows.

```
{"op":"pages"}                       -> {"ok":true,"pages":[{"url":"/docs/x","page":"routes/docs/[slug]","value":"{ slug: \"x\" }","opens":"routes/docs/[slug]"}]}
{"op":"render","url":"/docs/x"}      -> {"ok":true,"title":"...","head":"...","body":"..."}
                                     or {"ok":true,"moved":"/login"}
{"op":"not_found","url":"/404"}      -> as render: the page of 404.html
a request that crashes               -> {"ok":false,"crash":"..."}, then the program ends
```

boink puts the parts into the shell and writes the files. The title and URLs are escaped there.

### 7.2 Finding the static parts

A new pass, `static.zig`, runs over the parsed templates of the whole app, after the plugins and before gen. It needs no types from Roc.

1. Start with everything static: each prop at its use, each component's place.
2. Walk from the layouts and pages down through what stays in the wasm. A live argument or a place inside a state block marks that prop or component as live.
3. Repeat until nothing changes (3 to 4 rounds in the probes).
4. Give gen the list of elements. For the browser it writes them with no children; for the export with the mark.

**Neighbouring cases become one.** In `{#match params.slug}` with 166 cases, a static case would still need code for each component. Neighbouring cases whose body is one static component with the same plain root element become one case: `"p1" | "p2" | ... => <article data-boink-static></article>`. Without it each document costs a component use, about 1.3 kB of wasm (`markdown-components-design.md` M1).

Imports that only static content uses need no work: Roc leaves out their code, and gives no warning [measured].

The probe of this pass is 390 lines of Zig on boink's own parser and lexer. It takes 0.05 s for 172 templates [measured]. In boink it can use the scopes of gen, which also expand snippets, so some parts that are live in the probe can be static later.

### 7.3 Build speed: where the time goes

The audit's 36 s for 166 pages is almost all one phase of Roc: lambda-set solving, which boink turns on with `--specialize=yes` for every command [measured, `roc build --timings`; source `main.zig` `roc_lower`]. It works through the view code of all documents each time.

| Export program, 166 documents | First build | After one edit | Rendering all pages |
|---|---|---|---|
| Today's code, `--specialize=yes` | 27 s | 19 s, of which 16 s lambda-set solving | 1.9 s |
| Today's code, `--specialize=no` | 12 s | 1.2 s | 1.9 s |
| **Static text kept out of Roc, `--specialize=yes`** | | **1.6 to 1.8 s** | **0.25 s** |

(All [measured].) The design takes the third row. `--specialize=no` gave the same HTML for the 167 pages here, but it has known compiler faults, one a silent wrong result (`docs/gpu/roc-compiler-bugs.md` 11 and 13), so a build must not rest on it. For the site's present hand-made exporter it is a good stopgap: add `--specialize=no` to the command.

**Static text kept out of Roc.** In the export build, gen writes each largest hole-free subtree of a template as one placeholder, an empty `<wbr>` with the name of the part, and its HTML into a side file. boink prints that HTML itself, by the rules of `View.render_page` (the two share test tables), and puts it into the pages. A file that prints a view itself (`.render`) keeps all of its text in the program, and boink says so.

**What the time was.** As built first, most of the export build was not Roc's front phases but LLVM, with `--opt=speed`. The program runs one time for less than a second, so it is now built with `--opt=dev`. On 166 documents a first build went from 117 s to 14.5 s, a build after an edit of code takes about 6 s, and after an edit of text 1.3 s. A program whose code did not change is not built again (`rebuild.zig`): `boink build` says "The code is that of the last build: roc did not run."

### 7.4 `boink dev`

As built, boink does not keep the export program running and does not render a page per request.

- After each good build boink runs the export program and writes **all** pages into the dev directory. The dev server answers each URL with its file, and a URL with no file with `404.html` and status 404.
- roc runs only for a program whose code changed. An edit of static text changes only the side file, so no program is built.
- When the wasm and the boot are those that the page has, the message is `pages`: the open page takes the text from its new file and keeps its state.
- There is no markup swap (level 2): an edit of anything that is in the wasm builds, and the page loads again.
- A page that crashes fails the build. The last good pages stay.
- On another system boink says one note and serves the app as without `.export`.

### 7.5 Runtime

- `runtime.js`: hydration does not adopt or remove the children of an element with `data-boink-static`. One condition in `adoptNode` [measured]. The check build's comparison of the page with the view skips them too.
- **Hydration that repairs.** When hydration must make such an element new, it is empty. The runtime then gets the page's file again and fills it. This happened in a probe: the export had the markers of a title that the browser's view did not have, and the sidebar came out empty. So the two bodies must have the same nodes (7.1), and the repair must fill.
- As built, this is an add-on of its own, `pages.js`, which only an exported site loads; `router.js` has the hooks for it. When the path changes and the target has a file, the add-on gets the file first. The boot gives the pattern of the URLs with a file, so a page without a file opens with no fetch.
- A URL with no file: the host sends `404.html`, which has a mark, and the app starts on the not-found page for that URL, also when the router's patterns match it. After the event is sent, the static parts of the document and of the fetched page are matched **by their order**: rule 3 of 4.3 makes the order the same whatever the state is. Elements that are leaving with an `out:` transition are not counted. A part whose HTML is equal stays, so a sidebar keeps its scroll.
- Then title, head tags, scroll and focus. In a view transition the fill is inside it.
- `site.zig` `bootText`: with `.export`, `hydrate: true` when `#app` has a child element.
- `Web.base`, hashes, CSP and preload tags: no change.

## 8. Errors and messages

| Title | When | Text |
|---|---|---|
| (note in the summary) | A page with a parameter has no `pages` | `not rendered: docs/[slug] (no `pages`; 404.html answers it)` |
| (note in the summary) | A guard redirects at export | `not rendered: /members (its guard redirects to /login)` |
| (line in the summary) | More than 4 kB of a file's text is in the wasm | See 4.5 |
| EXPORT PAGE | A value's URL opens another page, two pages have one URL or file, two files differ only in case, a name is both a file and a directory, or a URL cannot be a file name (also on Windows) | ``The value `{ slug: "new" }` of `pages` has the URL /docs/new, which is the page routes/docs/new.`` |
| EXPORT CRASH | The list or a page crashes, or takes longer than 60 s. No file of the site is changed | `/docs/loads: ` and Roc's text |
| EXPORT TEXT | A placeholder is left in a page: a fault of boink | `boink did not find the text of a static part of the page, ...` |
| EXPORT SITE | `.export` with `Web.single` or `.urls(Hash)` | ``A page with a hash URL has no file of its own. Use `Web.site(...)` with path URLs.`` |
| EXPORT HOST | `.export` on a system with no export program | ``boink has no export program for this system: ... Build the site on one of them, for example in CI, or remove `.export`.`` |
| WEB ORIGIN | `origin` is not a scheme and a host | ``The origin `https://a.b/` of `.export` ends with `/`. ...`` |
| HEAD ELEMENT | Something else in `<boink:head>` | `` `<boink:head>` takes `<meta>` and `<link>`. Put a script in `www/index.html`.`` |
| STATIC SCRIPT (warning) | A `<script>` element in static content | ``This script does not run when the reader comes by a link. Use a custom element, or put it in `www/index.html`.`` |

The check of the file names is one in `export.zig` (`check`), in boink and not in the export host: it runs on the list of pages, before the first render and before a file of the site is written. It is the same on each system, so a site that builds on Linux also builds on macOS and Windows.

| Choice | Reason |
|---|---|
| Upper case by the NTFS table of Zig's std (`std.os.windows.toUpperWtf16`) | The std has no Unicode lowercase. This table also has the letters that are not ASCII, such as `ü` and `Ü` |
| Directories are compared too | `Docs/a` and `docs/b` are two directories on Linux and one on macOS |
| Not checked: Unicode normalization | macOS can take two forms of one letter for one name. No case of it is known in a site |
| Not checked: files of `www/` and `public/` against pages | The check is of the URLs only |

No message is about static or live content being wrong: there is nothing the author can get wrong. The type of `pages` is checked by Roc, at its line.

## 9. Rejected alternatives

| Alternative | Why not |
|---|---|
| A mark for static content, `<boink:static>` (the first version of this design) | The compiler can decide the same. The mark needed five error messages and let no live component stand inside an article |
| One line for a page, or a default in `Build.roc` | The same reasons. It is the nearest step back if the automatic rule disappoints |
| An option that fails the build when a page is not static | Nobody has asked for it. The summary and the file size say the same |
| Marked live parts ("islands"), each with its own mount and props as data | Props must be encoded, state cannot be shared, and the header restarts on each page |
| Deciding for a whole page | One live component would put the whole text into the wasm, with no word from the author |
| Marking runs of neighbours with comments, not elements | Fewer marks in a mixed article, but a new kind of region in the engine and runtime. Can come later |
| Names on the static parts in place of their order | Longer HTML and wasm, and names would differ for merged cases |
| Export by default | Each build of a routed app would need a second program, and builds on other systems would fail |
| A command `boink export` | `boink build` writes the site; two commands could give two different sites |
| Rendering in Node or a browser from the wasm | Needs another program, and the release wasm has no static render |
| An exporter that each app writes with `Html.render` and basic-cli | Works today (the audit), but every app repeats it, and the content is still in the wasm |
| A list of URLs in `Build.roc` | Far from the page, not typed, and `Build.roc` cannot read the app's modules |
| Finding pages by following links | Misses unlinked pages, and a wrong link becomes a page |
| `.md` files as route files (`Page.md`) | Useful, but its own feature: a layout cannot read a page's headings yet |
| Head tags that are live in the browser | Nobody reads them there |
| Prefetching pages when the pointer is over a link | Can come later inside `router.js`; it costs traffic |
| `{@html}` | No need found. Highlighted code comes from the plugin as elements, and scripts may change static parts |

## 10. Probes

In the session scratchpad, `export-probe/`. The Markdown is the audit's generated text (602 kB, 166 documents). The header is the audit's `isl` header, here as the layout of a routed app. `az/src/autostatic.zig` is the pass of 7.2 as a program that writes both versions of an app's templates; the released boink then built both.

| Checked | Result |
|---|---|
| The pass on section 3's page | It compiles with the released boink (without `<boink:head>`). The sidebar and `Intro` are static. `Loads` stays live here, because the example's paragraphs are under 64 bytes |
| The pass on a page of 18 traps (a script function that reads the model, `nav`, a lambda that captures state, an unknown name, slots, a component used with a static and a live prop, a custom element with and without a handler) | 17 as the rules say. The custom element with a handler lost its content, which rule 6 forbids: the probe does not have rule 6. The unknown name stayed live |
| The pass on the 170 directories with templates in `examples`, `tutorial` and `templates` | It ends on each. 16 of the 296 templates get a static part. I read all 16: titles, images, menus with `route == Index`, `<style>`; one was a form control with `bind:`, which rule 6 forbids and the probe does not have. In `templates/new/web-routes` the menu of the root layout showed the gap that is now the second half of rule 5; the probe does not have that half either. `ssr`, `routes`, `loads`, `todomvc`, `comps`, `slots` and `docs_md` have none: short texts, or state around them. **`docs_md` shows its documents with `{#if page == ...}` on a field of the model, so its text would stay in the wasm (rule 3).** Such a site must move to routes to gain |
| 166 documents, three with live components in a sentence, in a list item and between blocks | Hydrated. 9 moves by link, 3 times Back, once Forward, and Home to a page: each time the page's DOM was equal to the exported file (comments and counters left out). The counters worked wherever a page has them. No page load happened in the link, Back and Forward moves. The probe wrote the titles into the files from a list, so they are not proof of 7.1 |
| 42 of the pages opened by URL | All hydrated |
| Wasm sizes | Table in 4.4. With no live part: 164 kB, 75 kB gzip |
| 166 documents imported and used in static parts only | No byte of them in the wasm |
| First visit and click times | Section 5, with the site that has no live part in its articles |
| A missing page | A normal page load, and the host's `404.html` |
| Printing static text outside Roc | 166 of 166 files equal |

Not checked: the pass inside gen, snippets, rule 6 (from known browser behaviour), rule 4 in a browser, rule 5 for layouts, leaving transitions, `<boink:head>`, the export flavor of the platform (basic-cli was used), `boink dev`, real GitHub Pages, Firefox and Safari, screen readers, the final design with its fonts and longer pages.

## 11. Tests

| Test | Where |
|---|---|
| Each rule of 4.3, both answers, as the trap page of the probe; a layout that prints the unknown URL on `404.html`; the fixpoint over uses; merged cases | Zig tests of `static.zig`, and `boink explain` goldens in `tests/boink/static_*` |
| **The static parts are right:** each exported page is opened in Chromium with a build that has everything live; after hydration its DOM must equal the exported file. Run on `examples/export` and the site | A script, also useful for an app's own CI |
| No `.export`: the generated modules are the same as before | The present goldens |
| `pages`, each message of section 8 | `tests/boink/`, one case for each, as `err_route_*` |
| The static printer equals `Html.render` on each example and on void elements, escapes, SVG and `<pre>` | Zig test and `roc test` on one list of cases |
| `Html.head_of`: order, last wins, escapes | `expect`s in `packages/core/View.roc` |
| Files, 404, sitemap, base, guard shell, a second build removes old pages | `tests/boink/site_export` |
| Hydration keeps a static part that a script changed; a repaired part is filled; click, Back, redeploy, failed fetch, two quick clicks, fragment, `out:` transition, a `<select>` and a custom element in a mixed page | A web spec on a new example `examples/export` |
| Without JavaScript the text and links are there | The same example, HTML checked as text |
| The wasm has no text of a static part | The same example: search the wasm for a marker |
| Dev: an edit of static text runs no build | The dev server's tests |

## 12. Work packages

All are built. The DOM comparison of E10 is `scripts/static-dom.sh` (its case `example` is `examples/export`).

Packages in one row of the first column can be built at the same time. Rows 1 and 2 do not depend on how static parts are found. Each package leaves the tests green.

| Row | WP | Work | Files | Needs |
|---|---|---|---|---|
| 1 | E1 | The export platform: `export.roc`, the protocol, the plugin host built for it; `App.export`; `Routes.export` | `platforms/web/export.roc`, `platforms/plugin/host/main.zig`, `build.zig`, `flavor.zig`, `packages/core/App.roc`, `routes.zig` | |
| 1 | E2 | `<boink:head>`: `View.head`, `Html.head_of`, `examples/ssr` | `packages/core/View.roc`, `packages/html/Html.roc`, `schema.zig`, `gen.zig`, `examples/ssr/Shell.roc` | |
| 1 | E3 | Runtime and router: leave, fill and match `data-boink-static`; fallbacks; the last 20 pages. Tested on hand-written pages | `platforms/web/www/runtime.js`, `router.js` | |
| 1 | E4 | The pass `static.zig` with its `explain` rows. It changes no output yet | new `zig/boink/src/static.zig`, `main.zig` | |
| 2 | E5 | `Web.export`, `pages`, writing the pages, 404, boot, summary, EXPORT messages | `packages/plugin/Web.roc`, `platforms/plugin/main.roc`, `plugin.zig`, `known.zig`, `routes.zig`, `site.zig`, `hosts.zig`, `main.zig` | E1 |
| 3 | E6 | gen writes the two versions; merged cases; titles; the `wasm:` lines | `gen.zig`, `main.zig` (`stage`), `site.zig` | E3, E4, E5 |
| 3 | E7 | Static text kept out of Roc in the export build | `gen.zig`, new `zig/boink/src/statichtml.zig`, `main.zig` | E5 |
| 3 | E8 | `origin`: canonical, `sitemap.xml` | `site.zig` | E2, E5 |
| 4 | E9 | `boink dev`: pages from the export program, the `static` message | `dev.zig`, `devserve.zig`, `dev-client.js` | E6, E7 |
| 4 | E10 | `examples/export`, the DOM comparison, GUIDE, RECIPES (GitHub Pages workflow), CHANGELOG | docs, example, `scripts/` | E6 |

E6 and E7 both change `gen.zig` and `main.zig`: build them one after the other if one person cannot merge them. E1 and E5 alone already replace the hand-made exporter: the site can be published with complete pages and all text still in the wasm. E6 makes it small, with no change to the site's source.

## 13. Questions for the owner

Decided: page loading (c); no mark for static content.

1. **Is a report enough,** or should a build fail when a page's text gets into the wasm? Recommended: the report. A limit can be added later.
2. **Is export something an app asks for?** Recommended: yes, with `.export({})`.
3. **Is x86_64 Linux enough at first?** Recommended: yes, as for plugins. GitHub Actions is that. On a Mac, `boink dev` of such an app cannot work until the host is ported. A site with Markdown cannot be built there today either, because plugins have the same limit.
4. **Are the names right:** `export`, `pages`, `<boink:head>`?
5. **Should boink allow an inline script in the app's own `www/index.html` by adding its hash to the policy?** Recommended: yes, as a small separate change. It saves one request before the first paint.
6. **Canonical links and `sitemap.xml`: now or later?** Recommended: now, if E8 stays small. They are the reason for `origin`.
