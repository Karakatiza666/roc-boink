---
description: "Declare plugins in Build.roc, and make pages from Markdown files with the markdown plugin."
---

A **plugin** lets an app use a source format that boink does not read, such as Markdown or a data file. A plugin can also make a module that has no file. The plugin gives boink template text, and boink compiles it like a `.boink` file, or it gives a Roc module. boink reports an error at the line of your source file.

## Build.roc

`Build.roc`, next to `app.roc`, names the plugins that the app uses:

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

The markdown plugin is not in the release bundles. Name it, the plugin platform and the plugin package by paths into a checkout of the repository, as the sample shows. This website is built with it. For your own plugin, the plugin platform and package are also in each release.

`Build` also has the field `web`, which sets the output of a web build. See [Release build](/docs/web/release) and [Static export](/docs/web/static-export).

| Kind of plugin | What it is | What it can do |
|---|---|---|
| Roc plugin | A Roc package that exports a plugin | Only compute. It reads no files and uses no network |
| Exe plugin | A program of your project | Everything that you can do. boink runs it only when its file has the pinned `sha256` |

`Build.roc` can also name [npm packages](/docs/web/assets#packages-from-buildroc) and [what a web build writes](/docs/web/release).

An Exe plugin is as trusted as a build dependency. `boink plugin pin app.roc` writes its `sha256` into `Build.roc`. `--no-plugins` runs none, and `--verify-plugins` runs each twice and fails when the outputs differ.

## Assets and modules from files

A plugin can also make asset files and Roc modules from the bytes of files, such as the models and images of a game. The plugin names the source directories. boink gives it the files in batches, and after a change only the batch of the changed file runs again.

A plugin can ask for a tool, such as an image encoder. You give the path and the `sha256` of the tool in the options of the plugin. `boink plugin pin app.roc` writes the `sha256`. boink runs no program that `Build.roc` does not name.

[RECIPES.md](https://github.com/Karakatiza666/roc-boink/blob/master/docs/RECIPES.md#a-plugin-for-assets) shows how to write such a plugin.

## The markdown plugin

The markdown plugin makes a template from each `.md` file beside `app.roc`, except `README.md`. A page with no script is a component: `intro.md` is `<Intro />`.

| Option | Does |
|---|---|
| `holes: Bool.True` | `{expr}` in the text is a hole, and lines that start with `{#`, `{:`, `{/` or `{@` are blocks. `\{` is a brace |
| `folder: "content"` | The `.md` files of this directory and its subdirectories are pages too |
| `elements: { ... }` | A component of your app shows an element of the page |
| `link: \|to\| ...` | Rewrites each link and image destination. `Err(text)` is the error `LINK` |
| `highlight: f` | Gives the tokens of each code block, as `<span class="tok-kind">` |

A file in the `folder:` directory gets a module name from its path: `content/web/getting-started.md` is `WebGettingStarted`.

The page is CommonMark with the pipe tables of GitHub. It can have a `<script lang="roc">` and HTML. Front matter between two `---` lines becomes `meta`:

```md
---
title: Guide
draft: false
---
```

`Guide.meta.title` is then a `Str`. Text, `true` and `false`, whole numbers, decimals and lists of strings are allowed. Other YAML is the error `FRONT MATTER`.

Each heading gets an `id` from its text, or from `{#name}` at its end. The module has `headings : List({ level : U64, id : Str, text : Str })`, so a page can show a table of contents from `Guide.headings`.

## Your own elements

```roc
import "H2.boink" as h2 : Str
import "Tabs.boink" as tabs : Str

# In the options:
elements: { h2: Static("H2", h2), code_block: Use("Tabs", tabs) },
```

`Static` copies the markup of the component into the page when the app builds, so it costs what plain markup costs. A `Static` component can use its props, `{#if}` on a prop and `{@render children()}`, but no state. `Use` writes a use of the component. The component can have behavior, and each use adds about 1.3 KB of wasm.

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

For diagrams, see [Diagrams](#diagrams). To read Markdown at run time, use the package `md`. `Md.parse(text, Md.default)` gives a tree of blocks that you show with a view in Roc.

## Diagrams

A code block with the language `mermaid` becomes a [Mermaid](https://mermaid.js.org/) diagram, a drawing in SVG. The markdown plugin draws it when the app builds, so the browser loads no diagram library. The package [mermaid-diagram](https://github.com/Karakatiza666/mermaid-diagram) draws the diagrams. There is no option to turn on.

There are nine kinds. In each example below, the first block is the text inside a `mermaid` code block, and the drawing follows it.

### Flowchart

A `flowchart` (or `graph`) shows steps and the links between them.

```text
flowchart TD
  accTitle: From a Markdown file to a page
  md[Guide.md] --> plugin[Markdown plugin]
  plugin --> check{Errors?}
  check -->|no| page[Page]
  check -->|yes| stop[Build stops]
```

```mermaid
flowchart TD
  accTitle: From a Markdown file to a page
  md[Guide.md] --> plugin[Markdown plugin]
  plugin --> check{Errors?}
  check -->|no| page[Page]
  check -->|yes| stop[Build stops]
```

### Sequence diagram

A `sequenceDiagram` shows messages in the order of time.

```text
sequenceDiagram
  Browser->>Server: GET /todos
  Server-->>Browser: The list
  Note over Browser: The page updates
```

```mermaid
sequenceDiagram
  Browser->>Server: GET /todos
  Server-->>Browser: The list
  Note over Browser: The page updates
```

### Entity relationship diagram

An `erDiagram` shows the tables of a database and how they relate.

```text
erDiagram
  USER ||--o{ TODO : owns
  TODO {
    int id PK
    string title
  }
```

```mermaid
erDiagram
  USER ||--o{ TODO : owns
  TODO {
    int id PK
    string title
  }
```

### Class diagram

A `classDiagram` shows types, their members and how they relate.

```text
classDiagram
  Shape <|-- Circle
  Shape <|-- Square
  Shape : +area() F64
```

```mermaid
classDiagram
  Shape <|-- Circle
  Shape <|-- Square
  Shape : +area() F64
```

### State diagram

A `stateDiagram-v2` shows the states of a thing and what changes them.

```text
stateDiagram-v2
  [*] --> Loading
  Loading --> Ready : data
  Loading --> Failed : error
  Failed --> Loading : retry
```

```mermaid
stateDiagram-v2
  [*] --> Loading
  Loading --> Ready : data
  Loading --> Failed : error
  Failed --> Loading : retry
```

### Bar and line chart

An `xychart-beta` (or `xychart`) shows numbers as bars and lines.

```text
xychart-beta
  title "Todos done"
  x-axis [Mon, Tue, Wed, Thu, Fri]
  y-axis "Todos" 0 --> 10
  bar [3, 5, 4, 8, 6]
```

```mermaid
xychart-beta
  title "Todos done"
  x-axis [Mon, Tue, Wed, Thu, Fri]
  y-axis "Todos" 0 --> 10
  bar [3, 5, 4, 8, 6]
```

### Pie chart

A `pie` shows the parts of a whole.

```text
pie showData
  title Requests by method
  "GET" : 72
  "POST" : 18
  "DELETE" : 10
```

```mermaid
pie showData
  title Requests by method
  "GET" : 72
  "POST" : 18
  "DELETE" : 10
```

### Gantt chart and timeline

A `gantt` shows tasks on an axis of time. A `timeline` shows events in order. [The package page](https://github.com/Karakatiza666/mermaid-diagram#readme) has an example of each.

### Names and descriptions

A line `accTitle: Sign in` gives the diagram its name for screen readers. Without it, the name is the kind of the diagram, and the title of a chart. A line `accDescr: How a user signs in.` gives it a description.

### Colors

A diagram has default colors for a white background. Your CSS changes them with custom properties. The diagrams on this page get the colors of the site, so they follow its light and dark theme.

```css
figure.mermaid {
  --mermaid-background: var(--page);
  --mermaid-node: var(--page);
  --mermaid-border: var(--ink);
  --mermaid-text: var(--ink);
  --mermaid-line: var(--ink);
  --mermaid-label: var(--page);
  --mermaid-group: var(--panel);
  --mermaid-note: var(--panel);
}
```

| Property | What it colors |
|---|---|
| `--mermaid-background` | The background, hollow arrow heads, message numbers, shadows, thin borders between the shapes of a chart |
| `--mermaid-node` | The inside of boxes: nodes, participants, entities, classes and states |
| `--mermaid-border` | The outlines of boxes, subgraphs and notes, and the lifelines |
| `--mermaid-text` | All text |
| `--mermaid-line` | Edges, messages and relations, the frames of `loop` and `alt`, and the axes and lines of charts |
| `--mermaid-label` | The box behind the text of an edge |
| `--mermaid-group` | The inside of a subgraph, sections and events of charts, days off in a Gantt chart |
| `--mermaid-note` | The inside of a note |
| `--mermaid-series-1` to `--mermaid-series-8` | Bars, lines, slices, tasks and periods of charts |

A property that you do not set keeps the default color. A color that the diagram sets with `style`, `classDef` or `linkStyle` stays as written in both themes. If you set `fill` there, set `color` too.

### Size

A wide diagram shrinks to the width of its place, so its text gets small. To scroll it sideways instead:

```css
figure.mermaid { overflow-x: auto; }
figure.mermaid > svg { max-width: none !important; }
```

The text is measured with the font Inter. If your page has no Inter, the browser uses another font, and a label can be a little wider or narrower than its box expects.

### Errors and limits

A diagram that does not draw stops the build with the error `MERMAID` at its line in the `.md` file. To show the text as code, give the block another language, such as `text`.

These are not supported:

- Other kinds of diagram, such as `mindmap`
- Front matter (`---`)
- `click` and links
- HTML in labels, except `<br>` in charts
- `%%{...}%%` directives
- `rect` in a sequence diagram, and `note` and `namespace` in a class diagram
- Holes: a brace is plain text
- The theme colors in a renderer that does not know `var()`, such as the SVG renderer of Blitz. It shows the default colors

Charts have limits, such as 50 slices in a pie. [The package page](https://github.com/Karakatiza666/mermaid-diagram#limits) lists them.
