# Markdown pages: exported headings and custom elements

Status: W1 to W6 are built (2026-12-27), W7 is not. What differs from this text is in section 10. Before that, a small prototype of the main parts was run in a scratch copy (section 9). Labels: **[measured]** run in that copy, **[source]** read in the named file, **[inferred]** reasoning only.

## 0. Missing features

**The recommended design needs no new Boink language or compiler feature.** It changes `plugins/markdown` only. These gaps shaped it. None of them blocks the site. Each needs the owner's word before anyone builds it.

| Id | Gap | Evidence | How the design avoids it |
|---|---|---|---|
| M1 | A component use with constant props and static content is not folded into static markup. Each use makes functions in the module, and Roc compiles all of them | [measured] 5 pages with a component for each h2, p, a and code block (400 uses): stopped at 170 s. The same pages as plain markup: 9 s. Table in 4.2 | `Static`: the plugin copies the component's markup into the page at build time |
| M2 | A component or a snippet cannot be passed as a value, and a module does not export its snippets | [source] `<Child>` is `Child.view(...)` of a named module (TEMPLATES_DESIGN 4.3). A prop has a type in `Props`, and a component has no type to write there. [measured] `{@render Snips.h2("a")}`: "Snips is in scope, but it has no associated h2" | The components are named in `Build.roc`, not passed by the page |
| M3 | A plugin sees one file at a time. `load` gets a name and `update` gets paths, neither gets texts. So the plugin cannot make a module that lists all pages | [source] `packages/plugin/BoinkPlugin.roc:36-37` | A hand-written `Nav.roc` reads `Intro.meta` of each page. Its order is the sidebar's order |
| M4 (built, section 10) | `.md` files are read only next to `app.roc`, not in subdirectories. `routes/` takes `Page.boink` and `Layout.boink` only | [source] `zig/boink/src/main.zig:1701`, `zig/boink/src/routes.zig:511` | One short `routes/.../Page.boink` for each document (3.1). A script can write these |
| M5 | A plugin cannot name the files it needs before its first run. `deps` are known only after a run, and boink does not run it again | [source] `main.zig:1800-1816`, test at `main.zig:3194` | `Build.roc` imports the component text (`import "H2.boink" as h2 : Str`). Cost: an edit of that file builds the plugin runner again, 17 s [measured] |
| M6 | A component handler has no `Ctx`, and the web has no clipboard call | [source] TEMPLATES_DESIGN 4.6 "A component has no `Ctx` handlers"; only `Mobile.copy!` exists (GUIDE "Share, copy, haptics") | No "copy code" button in version 1 |
| M7 | `boink build` writes the same empty shell for each route. Page text is not in the HTML that GitHub Pages serves | [source] GUIDE "The site of a web build" | Not solved here. It matters for search engines and for readers with no JavaScript |

M1 is the one worth building later: with it, `Static` and `Use` (3.2) would be one thing. M5 is small and would remove the 17 s.

## 1. How it works today

| Step | When | Where |
|---|---|---|
| `Build.roc` names the plugin and its options | build | GUIDE "Plugins" |
| boink builds the plugin runner from `Build.roc` and keeps it under a key: `Build.roc`, the plugin's code, each `import "file"` | build | `zig/boink/src/runner.zig:100-160` |
| boink sends each `.md` file to `transform` | build | `plugins/markdown/Markdown.roc:75` |
| `Block.parse` and `Inline.parse` read it, `Render.doc` writes `.boink` text | build | `plugins/markdown/Render.roc:29` |
| boink compiles that text as a component. Text and tags are static, only `{e}` is a hole | build | TEMPLATES_DESIGN 5.9 |
| The page mounts `<Intro />` | run | |

So a document is a normal component module, with no Markdown at run time. `Md.parse` (`packages/markdown`) is the other way: a run-time parser for a view that the app builds with `{@render e}`. The plugin shares its parser and not its `Tree`.

**Styles today:** there are no options for them. The plugin writes bare tags (`<p>` `Render.roc:315`, `<h2 id>` `:324`, `<table>` `:330`, `<hr />` `:334`, `<blockquote>` `:344`, `<pre><code>` `:363`, `<code>` `:412`, `<a>` `:417`), so the app styles them by tag from outside. The one hook is `Fence` (`Render.roc:21`): a function from the text of a code block to markup, for one exact language.

**What `{@render e}` takes** (TEMPLATES_DESIGN 4.6, R1 to R4): a snippet of the file, a slot of the component with arguments, a layer 3 view, or a `View({})` value. Slot arguments are values. A slot is given at the use with `{#snippet name(args)}`.

| Need | Today | Missing |
|---|---|---|
| A1 headings | The ids are computed (`heading_ids`, `Render.roc:118`) and written into the tags only | No value has them |
| A2 metadata | **Done already.** Front matter is `Intro.meta`, a typed public record (`Render.roc:64`), readable from any module | Nothing in the plugin |
| B components | Tags are fixed in `Render.roc` | Any choice of tag, class or structure |
| B highlighting | `Fence.draw` replaces the whole block, one language each | A way to give tokens and keep the frame |

## 2. Need A: export the header content

`Intro.md` is the same in all options:

```markdown
---
title: Introduction
section: Start
order: 1
description: What Boink is.
---

## Install

Text.
```

### A1. Module values (recommended)

The plugin adds `headings` beside `meta`. The page passes both to a component of its own as props.

```
<!-- routes/docs/intro/Page.boink -->
<script lang="roc">
import Intro
import DocPage
</script>

<DocPage meta={Intro.meta} headings={Intro.headings}><Intro /></DocPage>
```

```
<!-- DocPage.boink -->
<script lang="roc" component>
Props : {
	meta : { title : Str, section : Str, order : I64, description : Str },
	headings : List({ level : U64, id : Str, text : Str }),
}
</script>

<div class="grid grid-cols-12">
	<boink:title>{meta.title}</boink:title>
	<header class="col-span-12"><p>{meta.section}</p><h1>{meta.title}</h1></header>
	<div class="col-span-9">{@render children()}</div>
	<nav aria-label="On this page" class="col-span-3">
		{#each headings as h (h.id)}<a href={"#${h.id}"}>{h.text}</a>{/each}
	</nav>
</div>
```

This is dependency injection by props: the document exports values, the page injects them. The sidebar reads the same values with no document mounted (`Intro.meta.title` in `Nav.roc`).

### A2. Arguments of a slot (`{@render}` with arguments, the owner's idea)

The plugin writes `{#render header(meta, headings)}{:else}{/render}` before the article. The page fills it:

```
<Intro>
	{#snippet header(meta, headings)}
		<h1>{meta.title}</h1>
		<nav>{#each headings as h (h.id)}<a href={"#${h.id}"}>{h.text}</a>{/each}</nav>
	{/snippet}
</Intro>
```

It works today with no compiler change [measured]. But the document then decides where the header stands, so a header above and a rail beside need two slots and a wrapper in the generated text. Each page repeats the snippets. The sidebar still needs module values.

### A3. A layout named in the front matter

`layout: DocPage` makes the plugin write `<DocPage meta={meta} headings={headings}><article>...</article></DocPage>`. The page is then `<Intro />`.

It works today [measured], and it is the shortest page. But the word `layout` in a file changes what the module is, a page cannot use the same document in two frames, and `layout` becomes a reserved key.

### Compare

| | A1 values | A2 slot arguments | A3 layout key |
|---|---|---|---|
| Compiler change | none | none | none |
| Release size, tiny app [measured] | 95,712 B | 96,170 B | 95,422 B |
| Not used | 0 B [measured] | 0 B [inferred] | 0 B |
| Holes | `{h.text}` and `{meta.title}` in `DocPage`; the article stays static | the same | the same |
| Type error | At `meta={Intro.meta}` in the page: "This record is missing the field: order" [measured] | At the hole that reads the field | In the text that the plugin wrote |
| Static render, hydration | Normal component | Normal slot | Normal component |
| Other platforms | Any | Any | Any |
| Sidebar and `<title>` | yes | no | no |

A route `Layout.boink` cannot get these values from its page: it has one slot, `children`, with no way up. So the header and the rail are in `DocPage`, and only the site header and the sidebar are in the layout.

## 3. Recommendation

- **A:** A1, module values.
- **B:** elements in `Build.roc`, each a normal `.boink` component. `Static` copies its markup at build time. `Use` writes a real component use.

### 3.1 What an author writes

`Build.roc`:

```roc
import md.Markdown
import "H2.boink" as h2 : Str
import "Prose.boink" as prose : Str
import "Link.boink" as link : Str
import "CodeBlock.boink" as code_block : Str
import Links
import Tokens

build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Markdown.plugin, {
			holes: Bool.True,
			elements: {
				h2: Static("H2", h2),
				p: Static("Prose", prose),
				a: Static("Link", link),
				code_block: Static("CodeBlock", code_block),
			},
			link: Links.check,
			highlight: Tokens.highlight,
		}),
	],
	web: Web.site("dist").base("/roc-boink"),
}
```

`H2.boink`, next to `app.roc`:

```
<script lang="roc" component>
Props : { id : Str, text : Str }
</script>

<h2 id={id} class="col-span-full grid grid-cols-subgrid">
	<a href="#{id}" aria-label="Link to {text}" class="col-start-1">#</a>
	<span class="col-start-2">{@render children()}</span>
</h2>
```

`CodeBlock.boink`:

```
<script lang="roc" component>
Props : { lang : Str, info : Str }
</script>

<figure class="col-start-2 bg-code [&_pre]:overflow-x-auto [&_pre]:p-4">
	{#if info != ""}<figcaption>{info}</figcaption>{:else}<figcaption>{lang}</figcaption>{/if}
	{@render children()}
</figure>
```

These are ordinary components. A `.boink` page can use `<H2 id="x" text="X">X</H2>` too, the editor checks them, and Tailwind finds the classes in the files.

### 3.2 `Static` and `Use`

| | `Static(name, source)` | `Use(name, source)` |
|---|---|---|
| Output for `## Install` | `<h2 id="install" class="..."><a href="#install" ...>#</a><span ...>Install</span></h2>` | `<H2 id={"install"} text={"Install"}>Install</H2>` and `import H2` |
| At run time | Static markup, no component, no hole | A component with a function for each prop |
| The component may have | `Props`, `import` lines of components, whole holes `{prop}`, `{#if prop == "x"}`, `{@render children()}` | Anything a component with no `Binds` may have |
| Cost of one more | About the bytes of its markup | About 1.3 KB of wasm, 0.1 s or more of build time [measured] |
| Use it for | Everything in prose | A few parts with behaviour, for example a tab strip |

`Static` can hold a real component: `<Tabs name={lang} />` inside a static element stays a use. So only the part that needs behaviour pays.

While you design, `Use` is faster to edit: a changed `H2.boink` is a normal component edit. With `Static`, the edit builds the plugin runner again (17 s, M5). Change one word in `Build.roc` to switch.

### 3.3 Types

```roc
Markdown :: [].{
	Options : {
		holes : Bool,
		elements ?: Elements,
		link ?: Str -> Try(Str, Str),
		highlight ?: Code -> Try(List(Token), Str),
	}

	## A component: its module name and the text of its `.boink` file.
	Element : [Static(Str, Str), Use(Str, Str)]

	Elements : {
		article ?: Element,
		h1 ?: Element, h2 ?: Element, h3 ?: Element, h4 ?: Element, h5 ?: Element, h6 ?: Element,
		p ?: Element, blockquote ?: Element, hr ?: Element,
		ul ?: Element, ol ?: Element, li ?: Element,
		table ?: Element, th ?: Element, td ?: Element,
		a ?: Element, img ?: Element, code ?: Element, code_block ?: Element,
	}

	Code : { lang : Str, info : Str, text : Str }
	Token : { kind : Str, text : Str }

	## In each module that the plugin makes:
	## headings : List({ level : U64, id : Str, text : Str })
}
```

Optional fields and functions in the options work with the pinned Roc [measured]. A wrong key in `elements` is Roc's type error in `Build.roc`.

| Element | Props it can take | `children` |
|---|---|---|
| `article` | none | the document |
| `h1` to `h6` | `level : U64`, `id : Str`, `text : Str` | the heading with its inline markup |
| `p` | none | the inlines |
| `a` | `href : Str`, `title : Str` | the inlines |
| `img` | `src : Str`, `alt : Str`, `title : Str` | none |
| `code` (inline) | `text : Str` | the text |
| `code_block` | `lang : Str`, `info : Str`, `text : Str` | the whole `<pre><code class="language-x">...</code></pre>`, with highlight spans |
| `blockquote` | `kind : Str`: `note`, `tip`, `important`, `warning`, `caution` or `""` | the blocks, without the `[!NOTE]` line |
| `ul`, `li`, `hr` | none | the items; the blocks; none |
| `ol` | `start : U64` | the items |
| `table` | `columns : U64` | `<thead>` and `<tbody>` |
| `th`, `td` | `align : Str`: `left`, `center`, `right` or `""` | the inlines |

A component declares only the props it wants. The plugin reads the names in its `Props` and gives only those. This is why `Use` needs the source too: boink warns (COMPONENT PROP) at each use that gives an unknown prop [measured].

`code_block` gets the `<pre>` as its children, not the bare text. White space in slot content collapses unless the `<pre>` is in the same text: a slot inside the component's own `<pre>` lost its line ends, also when written as `&#10;` [measured].

### 3.4 Rules of `Static`

1. The plugin parses each component once, in `configure`. It takes the markup after the script blocks.
2. `a={prop}` becomes `a="value"`, escaped. `{prop}` in text or in a quoted value becomes the escaped value. On a component tag, `a={prop}` becomes `a={"value"}`, a Roc string literal, since a text prop cannot hold a brace [measured].
3. `{@render children()}` stands exactly once for an element that has children, and not at all for `img` and `hr`.
4. `{#if prop == literal}`, `{#if prop != literal}`, `{:else if ...}` and `{:else}` are decided at build time. The literal is a string or an integer.
5. `import X` lines in the script go into the page's script. The same import twice is allowed [measured].
6. Any other `{...}`, any other Roc in the script and a `Binds` is the error PLUGIN CONFIG. The message says to use `Use`.

### 3.5 Build time and run time

| Build time | Run time |
|---|---|
| Markdown, front matter, slugs, links, tokens, `Static` elements | Holes `{e}` and block lines of the document, `Use` elements, the `{#each}` over `headings` in the page |

### 3.6 Slugs and headings

The slug rules do not change. `headings` gets the ids that `heading_ids` makes.

| Heading | Id [measured] |
|---|---|
| `## Two *words*` | `two-words` |
| A second `## Forms` | `forms-1`, then `forms-2` |
| `## Named {#a}` | `a`. An explicit id is kept first, so an earlier `# A` gets `a-1` |
| `## Über größe` | `Über-größe`. Only ASCII letters go to lower case, other characters stay |
| `## 日本語 テスト` | `日本語-テスト` |
| `## !!!` | none |
| `## Count {n}` | none: the text is not known at build time |

A heading with no id is not in `headings`. A component gets `id = ""` for it, so write `{#if id != ""}` around the anchor. A heading with a hole and an explicit id is in `headings`, and its `text` leaves the hole out. Headings in a quote, a list or an `{#if}` line are in the list too, as they have ids today. `level` lets the page filter where it passes the prop: `headings={Intro.headings.keep_if(|h| h.level == 2)}` [measured]. In the `{#each}` of `DocPage` the same filter is the error EACH SOURCE, because the list is a prop [measured].

Two explicit ids that are equal get no message today. This design adds none.

### 3.7 Front matter

No change: the YAML subset of `plugins/markdown/Front.roc`. For the site, each document has the same four keys (`title`, `section`, `order`, `description`), because the prop `meta` is a closed record. A missing or an extra key is a type error in the page that names the key.

### 3.8 Links

`link` gets the destination of each link and image, as written. `Ok(to)` is written in its place. `Err(text)` is the error LINK at the link. It is not called for `<https://...>` autolinks or for a destination with a hole. It works with no `a` element too.

```roc
Links :: [].{
	pages : List(Str)
	pages = ["/docs/intro"]

	check : Str -> Try(Str, Str)
	check = |to|
		if !to.starts_with("/") {
			Ok(to)
		} else if Links.pages.contains(to.split_on("#").first() ?? to) {
			Ok("/roc-boink${to}")
		} else {
			Err("The site has no page `${to}`.")
		}
}
```

The base path is then in one place, and a dead link stops the build.

### 3.9 Code blocks and highlighting

For each fenced or indented block, in this order:

1. A block with the language `mermaid` is a diagram (`Mermaid.roc`). `highlight` and `code_block` do not see it.
2. `highlight({ lang, info, text })` gives tokens. `lang` is the first word after the fence and `info` is the rest (`` ```roc app.roc `` gives `roc` and `app.roc`). `text` is the raw text, with no line end at its end.
3. The plugin writes each token as `<span class="tok-kind">text</span>`, or as plain text when `kind` is `""`. It joins neighbours of one kind.
4. The result, in `<pre><code>`, is the children of `code_block`.

The token texts joined must equal `text`. If not, it is the error HIGHLIGHT, so a stale token table cannot change the code that a reader sees.

`highlight` is a pure Roc function, so there are two ways to fill it:

| Way | How |
|---|---|
| Tokens from a build step (first) | A script runs Shiki over the code blocks with the grammars in `editors/vscode/syntaxes/` (`boink`, `roc`) and writes `Tokens.roc`, a table from `(lang, text)` to tokens. `Build.roc` imports it. A missing entry is `Err("run scripts/highlight.sh")` |
| A lexer in Roc (later) | A package with a small lexer for `roc` and `boink`. No script and no stale table |

Token spans are not free: about 130 B of wasm each, about 26 B after gzip [measured]. Give plain names `kind: ""`.

### 3.10 Defaults and what breaks

With no `elements`, `link` or `highlight`, the HTML is the same as today, byte for byte.

| Change | Who sees it |
|---|---|
| Each generated module has a public `headings`, and a `<script public>` when it had none | A document whose own script defines `headings` gets NAME CLASH: rename it. The goldens in `tests/plugin/golden/` change. 0 B when unused [measured] |
| `Markdown.plugin` has the type `Plugin(Options, State)` in place of `Plugin(Options, Options)` | Code that wrote the type by name: `plugins/markdown-mermaid` |
| `Render.Opts` has more fields | `tests/plugin/markdown/Rules.roc`, `Spec.roc` |

`{ holes: Bool.True }` in an existing `Build.roc` stays valid.

### 3.11 Errors

| Title | Place | Text |
|---|---|---|
| PLUGIN CONFIG | The plugin's line in `Build.roc` | ``H2.boink: `{id.concat(text)}` is not a value that is known at build time. A static element takes `level`, `id`, `text` and `{@render children()}`. Give this element as `Use`.`` |
| PLUGIN CONFIG | same | ``H2.boink: a static element shows its content one time. Write `{@render children()}` once.`` |
| PLUGIN CONFIG | same | ``H2.boink: `Props` has `colour`. The element `h2` gives `level`, `id` and `text`.`` |
| LINK | The link in the `.md` file | The text of `Err` |
| HIGHLIGHT | The first line of the block | The text of `Err`, or ``The tokens do not give the text of this block. Make them again.`` |

The first and LINK were seen in the prototype at the right places. A fault in the markup of `H2.boink` is boink's own error at `H2.boink`, since boink compiles that file too.

## 4. Need B: the options

### 4.1 The options as code

**B1. Component uses only.** `elements: { h2: "H2" }`, and the plugin writes `<H2 ...>` for each heading. The component is as in 3.1. This is `Use` for everything.

**B2. Slots: the page injects the elements (the owner's idea).** The plugin writes `{#render h2(h, content)}{:else}<h2>...</h2>{/render}` for each heading, and the page gives the element:

```
<Intro>
	{#snippet h2(h, content)}
		<h2 id={h.id}><a href={"#${h.id}"}>#</a>{@render content key={h.id}}</h2>
	{/snippet}
</Intro>
```

It works today [measured]. A slot argument is a value, so the inline markup of the heading must be a `View({})` that is built at run time: static text is no longer static, and holes and components in it are lost. Each page repeats all the snippets, because one page cannot hand its snippets to another (M2).

**B3. Build-time functions.** `elements: { h2: |h, inner| "<h2 id=\"${h.id}\">${inner}</h2>" }` in `Build.roc`. As cheap as `Static`, and it needs no parser for the component. But the markup is in Roc strings: no editor help, no check of the markup on its own, and quoting mistakes. It is a custom style more than a custom component.

**B4. Static copy of a component (recommended, with `Use` as the exception).** Section 3.

**B5. Run-time tree.** `{@render DocView.view(Md.parse(text, Md.default))}`, and the elements are Roc functions. A handler is left out of a `View({})`, and a hole in the text is not possible.

### 4.2 Costs [measured]

Release builds with `--opt=size`. A page has 8 h2, 32 paragraphs with a link each, 8 code blocks and 8 lists.

| App | Wasm | gzip | Build |
|---|---|---|---|
| 5 pages, plain tags (today) | 258,637 B | 87,452 B | 8.7 s |
| 5 pages, B4 `Static` for h2, p, a, code block | 302,229 B | 97,259 B | 4 s |
| the same with highlight spans | 459,268 B | 128,948 B | 8 s |
| 5 pages, `Use` for h2 and code block (80 uses) | 359,338 B | 93,077 B | 14 to 19 s |
| 5 pages, `Use` for h2, a, code block (240 uses) | 549,973 B | 101,448 B | 65 s |
| 5 pages, B1 for h2, p, a, code block (400 uses) | none | none | stopped at 170 s, also with `--opt=dev` |
| 1 page, B1 for all four | 202,427 B | 60,436 B | 22 s |
| 1 page, plain | 125,945 B | 51,668 B | 4 s |
| 1 page, B5 run-time tree | 282,384 B | 112,378 B | 7 s |
| 20 pages, plain | 748,991 B | 215,549 B | 12 s |

The times are single runs, several at once on one machine, so they show the order of size only. The `Static` rows used pages written by a script in the form that `Static` gives.

A site of 60 pages, extended from the 5 and 20 page rows, is about 2 MB of wasm and 0.55 MB after gzip, before highlighting [inferred]. All pages are in one file. Watch this number as pages are added.

### 4.3 Compare

| | B1 | B2 slots | B3 functions | B4 static | B5 run time |
|---|---|---|---|---|---|
| Compiler change | none | none | none | none | none |
| Static text stays static | text yes, props are functions | no | yes | yes | no |
| Scales to a docs site | no | no [inferred] | yes | yes | yes |
| The author writes a real component | yes | a snippet for each page | no | yes, a subset | no |
| Behaviour in an element | yes | yes | through a component tag | through a component tag or `Use` | no |
| Type error in a prop | Roc, at the `.md` line | Roc, at the snippet | none | the plugin, in `Build.roc` | Roc, in the view |
| Static render, hydration | normal | view rebuilt from data | normal | normal | the data is in the page twice |

### 4.4 Other platforms

The plugin's output is HTML. The `dvui`, `macos` and `android` targets refuse it today: "the dvui target has no element `article`" [measured]. Web and Blitz take it. With elements, an app can map `article`, `p` and the headings to native tags, but `em`, `strong`, `thead` and `tr` stay HTML. This design does not promise Markdown on native targets.

## 5. Work packages

In this order. Each leaves the tests green.

| WP | Work | Files | Tests |
|---|---|---|---|
| W1 | `headings` in the public script. One function gives the id and text of each heading, and `heading_ids` uses it | `plugins/markdown/Render.roc` | `Rules.roc`: a document with a duplicate, an explicit id, a hole and no text; one with no heading (`headings = []`); one with its own `<script public>`. Update `golden/md_Page.boink` and its map |
| W2 | `Element.roc`: parse a component into parts, expand it to an opening and a closing text (rules in 3.4) | new `plugins/markdown/Element.roc` | `expect`s in the file: attribute, text and component-tag values with `{`, `"`, `&`; `{#if}` true, false and `else`; each error once |
| W3 | Options and state: `elements`, `configure` with its errors, the `import` lines, every element of 3.3 through one function | `Markdown.roc`, `Render.roc`, `plugins/markdown-mermaid/MarkdownMermaid.roc` | `Rules.roc`: a table with one line for each element; `Use` with a subset of props; no elements gives today's text. `Spec.roc` passes with no change to its data |
| W4 | `link` and `highlight`, `info`, the `[!NOTE]` line | `Render.roc` | `Rules.roc`: `Ok` and `Err` of each; tokens that do not join to the text; `[!NOTE]` stays text with no `blockquote` element |
| W5 | One end-to-end case | `tests/plugin/run.sh`: case `md-elements` with one `Static`, one `Use`, a LINK error and a PLUGIN CONFIG error | itself |
| W6 | Show it: `examples/docs_md` gets `DocPage.boink` and `H2.boink`; GUIDE, RECIPES and CHANGELOG | docs, example | `tests/e2e/docs_md_test.roc`: a click in the rail goes to the heading |
| W7 | For the site: the Shiki script and `Tokens.roc` | the site's directory | The script fails when a block has no tokens |

Commands: `roc test plugins/markdown/main.roc`, `roc test tests/plugin/markdown/main.roc`, `zig build plugin-e2e`. Source maps: put an anchor at the element's place before the opening text, as `Out.put_at` does now. The children keep their own runs, so a Roc error in a hole still points at the `.md` line.

## 6. Questions for the owner

1. Is it right that `Static` components are a subset (no functions, no handlers), with `Use` as the exception?
2. Is `headings` a good public name, or should it be `meta.headings`? A field of `meta` would make every `meta` type longer.
3. Should M1 (folding in the compiler) or M5 (files that a plugin names) be planned? The site does not wait for them.
4. M7: is a site whose HTML has no text acceptable for the first release?

## 7. Not in this design

Search, the state of the active heading in the rail, `routes/` made from `.md` files, and checks of `#anchor` links between documents.

## 8. Alternatives not taken

- **Choosing `Static` or `Use` automatically.** A small edit of a component could then make a build ten times slower with no message.
- **Reading component files through `deps`.** The first build would have no text for them (M5).

## 9. The experiments

They ran in a scratch copy of `packages`, `plugins`, `platforms/web` and `platforms/plugin`, with Roc nightly 2026-12-16. The `boink` was a build of `8c21aff3`, which is ahead of `master`. The prototype, the 5 page `Static` app and the 80 use app were built again with a `boink` from `master`: the sizes were the same. HTML was checked with `scripts/prerender.mjs`. No browser was used, so hydration was not run.

The prototype covered `elements` for h2, p and a, plus `link`. It did not cover `highlight`, `headings`, `{#if}` in `Static` or the other elements. `headings` was tested in hand-written `.boink` files of the form that the plugin will write. The samples of 2 (A1), 3.1 (`H2`, `CodeBlock`) and 3.8 were compiled and rendered in a small app with `routes/`, with the components as normal uses.

## 10. Changes made while building

| Place | Change | Why |
|---|---|---|
| 3.4 rule 3 | `{@render children()}` stands once on each way through the `{#if}`s, not once in the text | `{#if id != ""}<a ...>{@render children()}</a>{:else}{@render children()}{/if}` is useful and safe. Content in an `{#if}` with no `{:else}` is still the error, because it could be lost |
| 3.4 rule 2 | A `{prop}` in `on...`, or in a name with `:` or `\|` (`class:x={kind}`), is PLUGIN CONFIG. So is text beside a `{prop}` in an attribute of a component tag | boink reads the first as code, and refuses the second |
| 3.4 | Comments of the component are left out of the copy | boink leaves them out too |
| 3.2, 3.11 | An optional field of `Props` that the element does not give is allowed with `Use` | The component has a default for it |
| 3.10 | A `headings` in the normal script of a document is NAME CLASH. In its own `<script public>` it is Roc's warning "duplicate definition" at its line in the `.md` file | boink checks names between the two scripts only |
| 3.10 | `golden/md_boink_report.txt` changes too: it names a line of the generated text, now 5 lines lower | `headings` stands before the text |
| 3.10 | The new fields of `Render.Opts` are optional, so `Spec.roc` and the old lines of `Rules.roc` keep their options | Smaller change |
| 3.2 | The `import` lines of all elements go into each document, used or not | No warning comes from an import that is not used |
| 3.1 `H2.boink` | A line end between a tag and text is dropped, as in each component. Write `</a> {@render children()}` on one line for a space | Seen in the browser test |
| M4 | `folder: "content"` makes the `.md` files of that directory pages: `content/web/getting-started.md` is `WebGettingStarted`. `Config` of the plugin API has the optional field `folders : List(Str)`, which any plugin can give. Rules: GUIDE "Pages in folders" | The site has 120 pages. A folder is an option, because an app may have `.md` files in a subdirectory that are no pages |
| W6 | `DocPage.boink` of `examples/docs_md` takes `title` and `headings`, not `meta` | The three pages have different front matter |
| 3.4 | An `{#if}` on `href` or `src` compares the text that the attribute gets: after `link`, percent-encoded. A destination with a hole is compared as its source, `{e}` | It saw the text of the page, so `link: \|_\| Ok("")` with `{#if href == ""}` gave `<a href="">` |

Hydration was run in Chromium on the check host: a page with a static `h2` (with a component in it), `blockquote` and `code`, `Use` for `a` and `code_block`, `link` and `highlight`. The runtime kept all 52 server elements, with no repair and no broken promise, also after an update.
