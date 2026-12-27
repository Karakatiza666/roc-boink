# The documentation website

An app of this repository's web platform, exported to static files. Its design is in [docs/design/docs-site-design.md](../docs/design/docs-site-design.md).

## Build it

You need the tools of the repository (`scripts/fetch-tools.sh`; `. scripts/roc-env.sh`), Node.js 22 or later, `boink` and the hosts:

```sh
tools/zig/zig build boink host plugin-host export-host
cd site
npm ci
node build.mjs     # writes dist/
node serve.mjs     # http://127.0.0.1:8790/roc-boink/
```

`build.mjs` makes the generated files (its top comment lists them), runs `boink build`, then `check.mjs`: links, anchors and missing pages. A link to a page that is not written yet is counted, and is no fault. `BOINK` and `ROC` name other programs. While you write, run `node build.mjs --prepare` once and then `boink dev app.roc`: an edit of a page shows in the browser by itself. After a new page, a new code sample or a new Tailwind class, run `--prepare` again.

The base path `/roc-boink`, the origin and the repository are in `Site.roc` only.

## Add a page

1. Find the page in `Nav.roc`. Its group and slug give the file: `boink/derived-values` is `content/boink/derived-values.md`. Only add an entry if the list has none.
2. Write the file. It starts with its `description`:

   ```md
   ---
   description: "One sentence for search engines."
   ---
   ```

3. Run `node samples.mjs content/boink/derived-values.md`, then `node build.mjs`. The page now has its URL, and the menus, the sidebar and the links to it work.

`Written.roc` and `Docs.boink` are made from the file names. Do not edit them, and do not commit them.

A page needs no title: the poster shows the one of `Nav.roc`. Start with a paragraph and use `##` for sections; "On this page" lists them. `###` is not in that list.

### Links

Write `[keys](/docs/boink/each#keys)`: the path with no base. The start page, Boink's Overview, is `/`. A page that `Nav.roc` does not have stops the build. A page that is not written yet shows as plain text, so link to it now; the link appears with the page.

### Code samples

Use the languages `boink` and `roc`; `sh`, `html` and others have no colours. A name after the language is the title of the panel: `` ```boink Counter.boink ``. Indent with tabs.

`samples.mjs` compiles each `boink` sample. One with a `<script>` is a whole file. For a part of a file, put what it needs in a comment before the block; the page does not show it:

```md
<!-- with
Model : { todos : List({ id : U64, text : Str }) }
-->
```

A sample is checked for the platform of its group; one in `boink/` for the web. `<!-- with dvui` as the first line of the comment names another platform (`web`, `blitz`, `dvui`, `macos`, `mobile`). A sample can import another file of the same page: a block named `Card.boink` or `Prices.roc`. A component is checked with the sample that imports it. `<!-- not checked: why -->` leaves a sample out, such as one that shows an error. `roc` samples are not compiled.

### Live parts

A component can stand anywhere in a page. Give the page a component script with `Binds : { demo : Demo.State }`, import `Demo` and the component, and write `<LiveCounter bind:demo={demo} />`. `content/boink/overview.md` is an example. The state is in `Demo.roc`; the frame with "Try it" is `Live.boink`.

Text and code stay out of the wasm by themselves. `boink explain` tells what is in it and why.

## How to write

- Say what the reader can do, then show it, then explain it. One idea in a paragraph.
- Short sentences and plain words, for readers whose first language is not English. No idioms.
- No praise ("simple", "powerful") and no history ("now", "new in 0.0.9").
- Call the reader "you". Use the present tense.
- The names of things are those of the compiler and of `docs/GUIDE.md`. Check each statement there or in the code, not from memory.
- A sample is as small as it can be and does something real. Prefer one that is in the repository's `tutorial/`.
- A note is for what goes wrong when the reader misses it. At most one or two on a page.
