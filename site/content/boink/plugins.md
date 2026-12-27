---
description: "Declare plugins in Build.roc, and make pages from Markdown files with the markdown plugin."
---

A **plugin** lets an app use a source format that boink does not read, such as Markdown or a data file, or make a module that has no file. The plugin gives boink template text, and boink compiles it like a `.boink` file. An error is told at the line of your source file.

## Build.roc

`Build.roc`, next to `app.roc`, says which plugins the app uses:

```roc
app [build] {
	pf: platform "../roc-boink/platforms/plugin/main.roc",
	plugin: "../roc-boink/packages/plugin/main.roc",
	md: "../roc-boink/plugins/markdown/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import md.Markdown

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })] }
```

**The markdown plugin is not in the release bundles yet.** Name it, the plugin platform and the plugin package by paths into a checkout of the repository, as above. This website is built with it. For your own plugin, the plugin platform and package are also in each release.

`Build` also has the field `web`, which sets where a web build goes: see [Release build](/docs/web/release) and [Static export](/docs/web/static-export).

| Kind of plugin | What it is | What it can do |
|---|---|---|
| Roc plugin | A Roc package that exports a plugin | Only compute. It reads no files and uses no network |
| Exe plugin | A program of your project | What you can. Boink runs it only when its file has the pinned `sha256` |

An Exe plugin is as trusted as a build dependency. `boink plugin pin app.roc` writes its `sha256` into `Build.roc`. `--no-plugins` runs none, and `--verify-plugins` runs each twice and fails when the outputs differ.

## The markdown plugin

It makes a template from each `.md` file beside `app.roc`, except `README.md`. A page with no script is a component: `intro.md` is `<Intro />`.

| Option | Does |
|---|---|
| `holes: Bool.True` | `{expr}` in the text is a hole, and lines that start with `{#`, `{:`, `{/` or `{@` are blocks. `\{` is a brace |
| `folder: "content"` | The `.md` files of this directory and its subdirectories are pages too |
| `elements: { ... }` | A component of your app shows an element of the page |
| `link: \|to\| ...` | Rewrites each link and image destination; `Err(text)` is the error `LINK` |
| `highlight: f` | Gives the tokens of each code block, as `<span class="tok-kind">` |

A file in a folder gets a module name from its path: `content/web/getting-started.md` is `WebGettingStarted`.

The page is CommonMark with the pipe tables of GitHub. It can have a `<script lang="roc">` and HTML. Front matter between two `---` lines becomes `meta`:

```md
---
title: Guide
draft: false
---
```

`Guide.meta.title` is then a `Str`. Text, `true` and `false`, whole numbers, decimals and lists of strings are allowed; other YAML is the error `FRONT MATTER`.

Each heading gets an `id` from its text, or from `{#name}` at its end. The module has `headings : List({ level : U64, id : Str, text : Str })`, so a page can show a table of contents from `Guide.headings`.

## Your own elements

```roc
import "H2.boink" as h2 : Str
import "Tabs.boink" as tabs : Str

# In the options:
elements: { h2: Static("H2", h2), code_block: Use("Tabs", tabs) },
```

`Static` copies the markup of the component into the page when the app builds, so it costs what plain markup costs. It can use its props, `{#if}` on a prop and `{@render children()}`, and no state. `Use` writes a use of the component: it can have behaviour, and each use adds about 1.3 KB of wasm.

| Element | Props |
|---|---|
| `h1` to `h6` | `level`, `id`, `text` |
| `a` | `href`, `title` |
| `img` | `src`, `alt`, `title` |
| `blockquote` | `kind`: `note`, `tip`, `important`, `warning`, `caution` or `""` |
| `code_block` | `lang`, `info`, `text` |
| `code` (in a line) | `text` |
| `ol` | `start` |
| `th`, `td` | `align` |
| `table` | `columns` |
| `article`, `p`, `ul`, `li`, `hr` | none |

For diagrams, name `plugins/markdown-mermaid` in place of `plugins/markdown`: a `mermaid` code block becomes an SVG when the app builds. To read Markdown at run time, use the package `md`: `Md.parse(text, Md.default)` gives a tree of blocks that you show with a view in Roc.
