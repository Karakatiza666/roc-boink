---
description: "Find the title of each boink error and warning, by theme, with its cause and cure."
---

boink reports each message under a title, with the file, line and column and a sentence that states how to repair it. This page lists the titles. Type errors of Roc come from Roc, at the lines of your template. A warning does not stop a build.

## Syntax of a template

| Title | Cause, and cure |
|---|---|
| `TAG MISMATCH`, `UNCLOSED TAG`, `UNEXPECTED CLOSING TAG` | Open and closing tags do not pair. Close each element |
| `BLOCK MISMATCH`, `UNCLOSED BLOCK`, `UNKNOWN BLOCK`, `BLOCK TAG`, `UNKNOWN TAG` | A `{#...}` block or `{@...}` tag is wrong or not closed |
| `UNCLOSED COMMENT`, `UNCLOSED STRING`, `UNCLOSED EXPRESSION`, `UNBALANCED EXPRESSION`, `EMPTY EXPRESSION` | Fix the comment, string or brackets |
| `ATTRIBUTE`, `ATTRIBUTE NAME` | An attribute without a name or value, or a name in braces. Write names as text |
| `SCRIPT` | A `<script>` inside an element, or the old `<script module>`. Put a `<script>` at the top level. For `<script module>`, run `boink migrate` |
| `ONE ROOT` | A part with several roots. Wrap them in one element |

## Imports by path

| Title | Cause, and cure |
|---|---|
| `IMPORT NOT FOUND` | No file at the path of an import or a tag. The message names a file of the same name in another directory, if there is one |
| `IMPORT PATH` | A form that Roc does not take (`$lib/`, `lib.a.Price`, `my-lib/`, a path above the directory of `app.roc`), or a relative path in a route file. Start the path with `/` |
| `IMPORT CASE` | The file on disk has other upper and lower case letters, or its name starts with a small letter |
| `NAME TAKEN` | Two imports, or an import and the file itself, have one name. Use `as` |
| `IMPORT CYCLE` | Files import each other. Move what both need into a third file |

## Names, model and scripts

| Title | Cause, and cure |
|---|---|
| `NO MODEL`, `MODEL` | No `Model` record alias in the script. Add one |
| `PROPS` | `Props` is not a record. Make it a record |
| `NAME CLASH` | Two things with one name, or a reserved `boink_` name. Rename one |
| `NEAR NAME` | Warning: a name that differs by one letter from a name that boink reads. Correct the name or use it |
| `NOT IN SCOPE`, `RESERVED NAME` | Nothing has that name here. Name a field, a definition or an item |
| `FUNCTION HOLE` | A function used as a value. Call it: `{total(model)}` |
| `MODEL IN AN ITEM` | `model` in an item reads everything. Name the fields |
| `CONST`, `CONST PLACE` | `{@const}` wrong or outside a block. Use a script function |
| `FILE NAME` | In the editor: the file name is no module name. Rename it |

## Blocks

| Title | Cause, and cure |
|---|---|
| `EACH`, `EACH KEY`, `EACH SOURCE`, `EACH PATTERN`, `EACH WRITE` | No key, a key from the index, a wrong source, or a write of a read-only item. Key by a field. Name the item |
| `SELECT` | `select` without `select={field}` on the `{#each}` |
| `LAZY TARGET`, `LAZY PLACE`, `LAZY OPTION`, `LAZY HANDLER`, `WINDOW GONE` | A lazy list where it cannot be, a wrong option, or the old `window=`. Follow the message |
| `MATCH`, `MATCH ELSE`, `MATCH BRANCH`, `MATCH WRITE`, `MATCH EACH` | Parts of `{#match}`. Use `{:case _}`, put braces on a branch that writes, and do not write a read-only payload |
| `AWAIT`, `AWAIT KEY`, `AWAIT TASK`, `AWAIT EACH` | Parts of `{#await}`: no task, a key that cannot be compared, or a write in a read-only value |
| `VIEW KEY`, `RENDER TYPE` | `{@render e}` cannot compare its value, or got a view with state. Add `key=`, or render at the root |
| `SNIPPET`, `SNIPPET TYPE`, `ARGUMENT TYPE`, `RENDER` | Two snippets with one name, a missing type, or wrong arguments |
| `REC ARG`, `REC EDGE`, `REC PLACE` | A recursive part breaks a rule. Render the next level from an `{#each}`, and pass shared parameters unchanged |
| `PLACE` | A directive on the wrong element, such as `animate:` off the root of a keyed item |
| `TABLE ROW` | An item of an `{#each}` in a table element has two elements. Put them in one element |

## Handlers and writes

| Title | Cause, and cure |
|---|---|
| `HANDLER`, `HANDLER PARAMETER` | No statements, or a missing parameter. Write `{\|_\| ...}` or `{\|_, ctx\| ...}` |
| `WRITE`, `STATEMENT` | The left side is not a field or an item |
| `RETURN` | No `return` in a handler. Use `if` or `match` |
| `WHILE READ` | A lambda in the condition of a `while` reads the model. Move the condition to a function of the script and give it the value |
| `DROP` | `drop` of something that is no `{#each}` item |
| `MODIFIER`, `QUIET IS GONE` | An unknown modifier. Remove `\|quiet` |
| `ON ATTRIBUTE` | A name that starts with `on` with no handler. Use `data-...` |
| `UNKNOWN EVENT`, `EVENT CASE`, `VALUE EVENT` | The platform has no such event, it is not in lower case, or the click is never sent |
| `KEY EVENT`, `KEY VALUE`, `KEY CODE` | A key event compared wrongly or with a name that does not exist |
| `QUERY` | boink has no `<boink:query>`. Declare a load |

## Elements and attributes

| Title | Cause, and cure |
|---|---|
| `UNKNOWN ELEMENT`, `UNKNOWN ATTRIBUTE`, `UNKNOWN VALUE`, `TYPED ATTRIBUTE` | The platform has no such element, attribute or value, or a typed one is text. Use braces |
| `DIRECTIVE`, `UNKNOWN DIRECTIVE`, `REFUSED DIRECTIVE`, `REFUSED ATTRIBUTE`, `REFUSED KIND`, `ROW KIND` | A directive that does not exist or that this platform refuses. The message names the one to use |
| `CLASS`, `STYLE` | Holes in class text, or `style:` with no CSS property |
| `INERT HOLE`, `SCRIPT URL` | A hole where nothing updates, or a `javascript:` URL |
| `SUBSCRIPTION`, `LEAVE HOLDS`, `PERSIST` | A wrong `<boink:...>` element, or one the platform does not have |

## HTML that a browser changes

These are warnings. The browser's parser would change the markup, so the page would differ from the template. Move the element where the message states.

`TABLE CONTENT`, `TABLE PART`, `NESTED ELEMENT`, `IMPLIED END`, `IGNORED ELEMENT`, `FOREIGN CONTENT`, `TEXT ELEMENT`, `LEADING NEWLINE`, `FOLDED NAME`, `CLICKABLE LINK`.

## Accessibility

| Title | Cause, and cure |
|---|---|
| `ARIA ATTRIBUTE`, `UNKNOWN ROLE` | A warning: not a WAI-ARIA 1.2 name, or not allowed on that role |
| `ARIA ID`, `UNKNOWN ID` | A reference to an `id` that no element has |

## Binds, forms and components

| Title | Cause, and cure |
|---|---|
| `BIND`, `BIND TYPE` | A wrong `bind:`, or a field type that cannot store what the input gives |
| `FORM`, `FORM PATH`, `FORM STATE`, `DUPLICATE` | A form bind out of reach, a path that is no field, nothing reads `state`, or a call that boink already makes |
| `BUTTON TYPE`, `RESET` | A button with no `type`, or `type="reset"`, in a form |
| `COMPONENT`, `COMPONENT PROP`, `COMPONENT CYCLE`, `SLOT` | A `Ctx` handler in a component, a prop given wrongly, two components that use each other, or a write of a slot argument |

## Effects and loads

| Title | Cause, and cure |
|---|---|
| `EFFECT CYCLE`, `EFFECT KEY`, `EFFECT DO`, `EFFECT FORM` | See [`<boink:effect>`](/docs/boink/boink-effect) |
| `LOAD`, `LOAD ARGUMENTS`, `LOAD NAME`, `LOAD PLACE` | A load line or its use is wrong, or a part has no element for it |
| `LOAD BODY`, `LOAD CACHE`, `LOAD CYCLE`, `LOAD EXPORT`, `LOAD WRITE`, `LOAD AWAIT` | The body reads the model, the cache is not allowed, two keys need each other, another file names the load, a write of the wrong cache, or `key=` on a load |
| `LOAD NOT MOUNTED` | Warning: add `{@load x}` or `{#await x}` |
| `LOAD WATERFALL` | A note of `boink explain`: two loads start one after the other. Mount the second earlier |

## Routes

| Title | Cause, and cure |
|---|---|
| `ROUTE FILE`, `ROUTE NAME`, `ROUTE PARAM` | A file or directory name that routes do not allow |
| `ROUTE CLASH` | Two pages match one URL |
| `ROUTE FALLBACK` | Warning: no not-found page. Add `routes/[...path]/Page.boink` |
| `ROUTE PAGES` | Warning: `pages` in a page whose URL has no parameter. Remove or rename it |
| `PAGE`, `LAYOUT` | A page with a slot, or a layout without `{@render children()}` |

## Web build and static export

| Title | Cause, and cure |
|---|---|
| `WEB PATH`, `WEB BASE`, `WEB BASE HASH`, `WEB ORIGIN` | A wrong output path, base or origin in `Build.roc` |
| `WEB SHELL`, `WEB CLASH`, `WEB HOSTS` | Your `www/` collides with what boink writes, or the shell lacks one `id="app"` element |
| `WEB SINGLE`, `WEB SINGLE ASSETS` | A file that cannot go into one HTML file, or an asset that is left out |
| `EXPORT SITE`, `EXPORT HOST` | Export needs `Web.site` with path URLs, on x86_64 Linux |
| `EXPORT PAGE`, `EXPORT CRASH`, `EXPORT TEXT` | A page cannot be rendered. The message names the page |
| `STATIC SCRIPT` | A `<script>` that does not run when the user arrives by a link |
| `HEAD ELEMENT` | Something other than `meta` or `link` in `<boink:head>` |
| `NO TEMPLATE` | A platform that needs a template, in an app without one |

See [Static export](/docs/web/static-export).

## Plugins

| Title | Cause, and cure |
|---|---|
| `PLUGIN CONFIG`, `PLUGIN KIND` | The plugin refused its options, or the kind does not exist |
| `PLUGIN EXE`, `PLUGIN PIN` | An Exe plugin's file is missing or changed. Run `boink plugin pin` |
| `PLUGIN RUNNER`, `PLUGIN CRASH`, `PLUGIN LIMIT`, `BOINK PLUGIN` | The plugin runner failed, crashed or gave too much output |
| `FRONT MATTER`, `UNCLOSED HOLE`, `LINK`, `HIGHLIGHT`, `MERMAID` | Errors of the [markdown plugin](/docs/boink/plugins), with [diagrams](/docs/boink/plugins#diagrams) |

## Views written in Roc

| Title | Cause, and cure |
|---|---|
| `LENS MISMATCH` | A lens reads one field and writes another |
| `LENS OUTSIDE SCOPE`, `WRITE OUTSIDE SCOPE`, `WRITE OUTSIDE LABELS`, `LENS OUTSIDE LABELS`, `UNKNOWN LABEL`, `NOT CHECKED` | A scope or write label does not cover what the code reads or writes, or names no field |

## Other

`BOINK CHECK` is the editor's note that the check could not run. `SCOPE CHECK` is a fault of boink. Report it.
