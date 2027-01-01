---
description: "This compact reference lists the script blocks, markup, blocks, directives, handlers and special elements of the .boink template language."
---

A `.boink` file has script blocks in Roc and markup. This page lists every construct, and the linked page explains it.

## The file

| Part | What it contains |
|---|---|
| `<script lang="roc">` | Imports, types, functions, loads. Only the names that boink reads are public |
| `<script public lang="roc">` | Definitions that other files use |
| `<script lang="roc" component>` | A component: `Binds` and `Props` |
| Markup | The view |

See [.boink files](/docs/boink/boink-files). The model is the type `Model`, or the name in `model="Name"`.

## Markup

| Construct | Rule |
|---|---|
| Elements | HTML and SVG names on the web. Each platform has its own set. `<x />` closes any element |
| Attributes | `a="text"`, `a={e}`, `a="text {e}"`, and a bare `a` for a boolean |
| `{e}` | A hole. It shows a Roc expression as text, which is escaped |
| `<!-- -->` | A comment, left out |
| Components | `<Card title={t} bind:c={a} />`. See [Props](/docs/boink/props) and [Bindable props](/docs/boink/bindable-props) |

See [Basic markup](/docs/boink/basic-markup).

## Names in expressions

| Name | Is |
|---|---|
| A field of the model | Its value |
| `model` | The whole model. A hole that reads it reads everything |
| An `{#each}` item, its index | In the body |
| `selected` | In an `{#each ... select=}` |
| A prop or a bind | In a component |
| `params`, `route`, `nav`, a layout's name | In a [route file](/docs/boink/routing) |
| A name from the script or an import | As in Roc |

A name that begins with `boink_` is reserved. A function that you use without a call, such as `{total}`, is the error `FUNCTION HOLE`: write `{total(model)}`.

## Blocks

| Block | Does |
|---|---|
| [`{#if c}{:else if c2}{:else}{/if}`](/docs/boink/if) | Shows a part |
| [`{#each src as x, i (key)}{:else}{/each}`](/docs/boink/each) | Repeats. Options: `select=`, `lazy`, `onrange=` |
| [`{#key e as k}{/key}`](/docs/boink/key) | Mounts its body again when `e` changes |
| [`{#match e}{:case P if c}{/match}`](/docs/boink/match) | A Roc `match`. Use `{:case _}`, not `{:else}` |
| [`{#await task}{:then v}{:catch e}{/await}`](/docs/boink/await) | Also `{#await t then v}`, with `key=` or `delay=`. Also takes a [load](/docs/boink/loads) |
| [`{#snippet name(a, b)}{/snippet}`](/docs/boink/snippet) | A part with parameters, shown with `{@render name(x, y)}` |
| [`{@render e}`](/docs/boink/render-view) | A view built in Roc |
| [`{#render name()}{:else}{/render}`](/docs/boink/render-slot) | An optional slot of a component |
| [`{@const x = e}`](/docs/boink/const) | A name inside a block |
| `{@load x}` | Keeps a [load](/docs/boink/loads) mounted |

`{@html}` does not exist.

## Directives

| Directive | Does |
|---|---|
| [`bind:value={p}`, `bind:checked`, `bind:group`](/docs/boink/bind) | Two-way: shows `p` and writes it |
| [`on<event>={...}`](/docs/boink/events) | A handler |
| [`class:name={e}`](/docs/boink/class) | Adds a class when `e` is true |
| [`style:prop={e}`](/docs/boink/style) | Sets one style property |
| [`transition:`](/docs/boink/transition), [`in:`, `out:`](/docs/boink/in-out) | Animation when a part enters or leaves |
| [`animate:`](/docs/boink/animate) | Animation when items of a list move |

## Handlers

`{|e| statements}`, or `{|e, ctx| ...}` when it needs [ctx](/docs/boink/ctx). The first parameter is the event data, and `_` when unused. The body is Roc, with writes such as `count = count + 1`, `item.done = !item.done`, `drop(item)` and [list edits](/docs/boink/list-edits). Modifiers: `onclick|prevent`, `onclick|stop`. See [Handlers](/docs/boink/handlers) and [Reducers](/docs/boink/reducers).

## Special elements

Each one works while its block is mounted. Only `<boink:title>` and `<boink:head>` have content.

| Element | Does |
|---|---|
| [`<boink:effect>`](/docs/boink/boink-effect) | A task or commands |
| [`<boink:window event="resize" on={...}>`](/docs/boink/boink-window) | A window event |
| [`<boink:every ms="1000" on={...}>`](/docs/boink/boink-every) | A timer |
| [`<boink:frame on={...}>`](/docs/boink/boink-frame) | Each animation frame |
| [`<boink:media feature="..." on={...}>`](/docs/boink/boink-media) | Color scheme, reduced motion |
| `<boink:key event="..." on={...}>` | Keys and shortcuts of the page ([web](/docs/web/events)) or of a window ([DVUI](/docs/dvui/keys), [macOS](/docs/macos/events): shortcuts only) |
| [`<boink:port name="..." on={...}>`](/docs/web/boink-port) | Messages from JavaScript |
| [`<boink:persist>`](/docs/boink/boink-persist) | Keeps a model value in storage |
| [`<boink:title>`](/docs/boink/boink-title) | The title of the page or window |
| [`<boink:head>`](/docs/web/boink-head) | `meta` and `link` of the rendered page |
| [`<boink:leave when={...}>`](/docs/boink/boink-leave) | Asks before the user leaves |

Not every platform has every element or directive. A template that uses a missing one gets an [error](/docs/boink/messages) at that place. The page of each one lists its platforms.
