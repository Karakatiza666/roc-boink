# The documentation website

An app of this repository's web platform, exported to static files. Its design is in [docs/design/docs-site-design.md](../docs/design/docs-site-design.md).

## Build it

You need the tools of the repository (`scripts/fetch-tools.sh`; `. scripts/roc-env.sh`), Node.js 22 or later, `boink` and the hosts:

```sh
tools/zig/zig build boink host plugin-host export-host
cd site
npm ci
npm run dev        # while you write: an edit of a page shows in the browser by itself
node build.mjs     # writes dist/
node serve.mjs     # http://127.0.0.1:8790/roc-boink/
```

`npm run dev` makes the generated files and runs `boink dev app.roc` with them; arguments go on to `boink dev` (`npm run dev -- --port=8001`). After a new page, a new code sample or a new Tailwind class, start it again. In a checkout that was not prepared, `boink check` and `boink dev` alone fail with `The file tokens.txt was not found`: the file is generated.

`build.mjs` makes the generated files (its top comment lists them), runs `boink check` and `boink build`, writes the index of the search, then runs `check.mjs` (links, anchors, missing pages, a page that the index lacks, the list of each platform) and `search-test.mjs`. A link to a page that is not written yet is counted, and is no fault. `BOINK` and `ROC` name other programs.

Four tests need a browser, Playwright of `scripts/fetch-tools.sh`, so `build.mjs` does not run them. Each starts `serve.mjs` itself: `node search-browser-test.mjs`, `node poster-test.mjs` (no title runs out of the poster, and the titles of the list of pages fit its column, and the one of the current page stays inside its bar, and a long list of pages leaves no empty space above the text), `node platform-test.mjs` (the platforms of the docs, the Docs menu under the name of the platform, and the old addresses) and `node discs-test.mjs` (the stored places of the discs).

The docs are read for a platform. `Nav.sections` is one ordered list of sections, with the pages of all platforms and the shared pages. The first part of a page's id tells whose it is: `web/ssr` is in the list of the web only, and `boink/each` is in the list of every platform. A shared page has one address. It shows the list of the platform that the reader chose last (`www/site.js`).

The base path `/roc-boink`, the origin and the repository are in `Site.roc` only.

## Publish

[`.github/workflows/site.yml`](../.github/workflows/site.yml) builds the site and publishes it at <https://karakatiza666.github.io/roc-boink/> on each push to `master`. A build that fails publishes nothing, so the site stays as it was.

To run it by hand: on GitHub, Actions, `site`, "Run workflow", branch `master`; or `gh workflow run site.yml --ref master`. A run of another branch builds the site and does not publish it.

The settings are on GitHub: Settings, Pages has the source "GitHub Actions", and Settings, Environments, `github-pages` lists the branches that can publish.

## Add a page

1. Find the page in `Nav.sections`. Its id gives the file: `boink/derived-values` is `content/boink/derived-values.md`. Only add an entry if the list has none. Put it where a reader of its platform meets it. No platform may have two pages with one title.
2. Write the file. It starts with its `description`:

   ```md
   ---
   description: "One sentence for search engines."
   ---
   ```

3. Run `node samples.mjs content/boink/derived-values.md`, then `node build.mjs`. The page now has its URL, and the menus, the sidebar and the links to it work.

`Written.roc` and `Docs.boink` are made from the file names. Do not edit them, and do not commit them.

A page needs no title: the poster shows the one of `Nav.roc`. Keep the title short, because it must fit on one line in the list of pages. `poster-test.mjs` checks this. Start with a paragraph and use `##` for sections; "On this page" lists them. `###` is not in that list.

### Links

Write `[keys](/docs/boink/each#keys)`: the path with no base. The start page, the Overview, is `/`. A page that `Nav.roc` does not have stops the build. A page that is not written yet shows as plain text, so link to it now; the link appears with the page.

A shared page links to a page that each platform has, such as `getting-started`, with `<PlatformLink page="getting-started" text="Getting started" />`. The page then needs the import:

```md
<script lang="roc" component>
import PlatformLink
</script>
```

A shared page about a feature that a platform does not have at all is in the `without` list of that platform in `Nav.platforms`: `without: ["boink/style"]`. The page keeps its address. It is not in the platform's list, and it says "Not available on DVUI." to a reader of that platform. The search names the platforms that have it. A page about a feature that works in part stays in the list and names the differences. An id that is no shared page stops the build.

To rename, move or remove a page, add its old address to `moved` in `redirects.mjs`. The build writes a page there that leads to the new address.

### Code samples

Use the languages `boink` and `roc`; `sh`, `html` and others have no colours. A name after the language is the title of the panel: `` ```boink Counter.boink ``. Indent with tabs.

`samples.mjs` compiles each `boink` sample. One with a `<script>` is a whole file. For a part of a file, put what it needs in a comment before the block; the page does not show it:

```md
<!-- with
Model : { todos : List({ id : U64, text : Str }) }
-->
```

A sample is checked for the platform of its group; one in `boink/` for the web. `<!-- with dvui` as the first line of the comment names another platform (`web`, `blitz`, `dvui`, `macos`, `mobile`). A sample can import another file of the same page: a block named `Card.boink`, `Prices.roc` or `Chart.js`. A block in a subdirectory, as `lib/ui/Card.boink`, is for `import /lib/ui/Card`. A component is checked with the sample that imports it. `<!-- not checked: why -->` leaves a sample out, such as one that shows an error. `roc` samples are not compiled.

### Icons

A component shows an icon of `@swisspost/design-system-icons` with two classes: `<button class="sp sp-sun" aria-label="Light theme"></button>`. The name is the one of the file in `node_modules/@swisspost/design-system-icons/public/post-icons/`. The icon has the colour of the text and the size of the font. Write both classes together and in full, because `icons.mjs` searches the `.boink` files for them. Run `--prepare` after you add one. A name that does not exist stops the build.

`icons.mjs` is a stand-in until a plugin makes a webfont with these classes. The markup stays the same then. The licence of the icons (Apache-2.0) is in the built site as `icons-LICENSE.txt`.

### Live parts

A component can stand anywhere in a page. Give the page a component script with `Binds : { demo : Demo.State }`, import `Demo` and the component, and write `<LiveCounter bind:demo={demo} />`. `content/boink/overview.md` is an example. The state is in `Demo.roc`; the frame with "Try it" is `Live.boink`.

Text and code stay out of the wasm by themselves. `boink explain` tells what is in it and why.

## Add a lesson

The lessons are the directories of [`tutorial/`](../tutorial). A page of the site is made from the directory each time the site builds, so there is nothing to copy:

- the text is its `README.md`;
- the files are all others that git does not ignore. `Page.boink` is open first. A picture has its name in the tree only.

To add one, write the lesson in `tutorial/`, then add one line to its track and section in `tutorial` of `Nav.roc`, and run `node build.mjs`:

```roc
("bindable-props", "Bindable props", "basics/11-bindable"),
```

These are the slug, the title and the directory. The URL is `/tutorial/basics/bindable-props`. Its number, previous and next, the menu and the lists follow from the order of the lines. A track with no lesson is in the menu with no link; when it gets its first one, also change what it `covers`.

`lessons.mjs` changes the text for the site:

| In the README | On the site |
|---|---|
| The title and the last line `Next: [...]` | Left out: the page has its own |
| A link to a lesson, `../12-slots` | Its page. "Templates, 2. List edits" becomes its title, as the numbers are others here |
| A link to a section of `docs/GUIDE.md` or `docs/RECIPES.md` | The docs page in the table `covered` of `lessons.mjs`, when it is written; else the section on GitHub |
| A link to another file | The file on GitHub. A file that does not exist stops the build |
| A code block `html` | `boink`, or `roc` when it is a part of a script |
| The first sentences | Also the description for search engines |

A lesson for the web with an `app.roc` gets "Run it". `##` is a label beside the text, so keep it short. From a page of the docs, link to a lesson with `[Each](/tutorial/basics/each)`.

## Search

The search finds pages and headings of the docs and the lessons. It needs no service.

| File | What |
|---|---|
| `searchindex.mjs` | After `boink build`, reads the text of `dist/`, parted at `h2` and `h3`, and writes `search-index.json` into `dist/` and `www/` |
| `www/search.js` | Loads the index at the first use of a field; answers the app on the port `search`; the keys that a template cannot handle |
| `www/search-match.js` | Matching and ranking, with no DOM |
| `Search.roc` | The state: the query, the results, the chosen one |
| `SearchField.boink`, `SearchResults.boink` | The two fields of the header and the list |

A result is the start of a page or a heading. Each word of the query must be in it: in the title, the heading, the text or the name of its group. The title counts more than a heading, a heading more than the text; a whole word more than the start of one, that more than the inside of one. A name of code is one word, so `{#each}` and `ctx.focus!` are found.

The index has the text of the last build: with `boink dev`, build once before. When you change the ranking, run `node search-test.mjs`; it has queries with the page that each should get. `node search-browser-test.mjs` tries the fields, the keys and the states in Chromium. It needs Playwright of `scripts/fetch-tools.sh`; `CHROMIUM` names a browser of your own.

## How to write

- Say what the reader can do, then show it, then explain it. One idea in a paragraph.
- Short sentences and plain words, for readers whose first language is not English. No idioms.
- No praise ("simple", "powerful") and no history ("now", "new in 0.0.9").
- Call the reader "you". Use the present tense.
- The names of things are those of the compiler and of `docs/GUIDE.md`. Check each statement there or in the code, not from memory.
- A sample is as small as it can be and does something real. Prefer one that is in the repository's `tutorial/`.
- A note is for what goes wrong when the reader misses it. At most one or two on a page.
