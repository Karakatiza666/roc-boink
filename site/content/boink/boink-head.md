---
description: "The boink:head element: add meta and link tags to the head of server-rendered and statically exported pages."
---

`<boink:head>` contains `<meta>` and `<link>` elements for the `<head>` of a page that is rendered to HTML. Search engines and link previews read these tags from the HTML file, before any script runs.

```boink Post.boink
<script lang="roc">
import core.Ctx

Model : { summary : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { summary: "Notes on tides." }
</script>

<article>
	<boink:head>
		<meta name="description" content={summary} />
		<meta property="og:title" content="Tides" />
	</boink:head>
	<p>{summary}</p>
</article>
```

## What it takes

The element has no attributes. It contains only `<meta>` and `<link>`, with text and `{holes}` in their attributes. There are no handlers and no directives, because nothing runs in these tags. Anything else is the error `HEAD ELEMENT`. A script goes in `www/index.html`.

Put it where an element can be, inside the root of the template. Put a block around it, not inside it:

<!-- with
Model : { draft : Bool }
-->

```boink
{#if draft}
	<boink:head><meta name="robots" content="noindex" /></boink:head>
{/if}
```

## Which tag is used

When two tags have the same `name`, the same `property`, or are both `rel="canonical"`, the last one is used. So a layout can give a default, and a page can give its own.

## Where the tags appear

| How the page is made | The tags |
|---|---|
| [Static export](/docs/web/static-export) | Written into the file of each page. A tag replaces the one of `www/index.html` with the same `name` or `property`. After the user follows a link in the app, the tags of the new page are copied from its file |
| [Your own server](/docs/web/ssr) | `Html.head_of(view, model)` gives them as text. Your server puts the text before `</head>` |
| `boink build` or `boink dev` of an app with neither | Not used. They add nothing to the WebAssembly program, and a change of the model changes no tag |
| Desktop and phone apps | Accepted, and nothing happens |

So do not use it for anything that must change while the app runs. The title is different. [`<boink:title>`](/docs/boink/boink-title) also works in the running app.

A static export with an `origin` writes the canonical link of each page itself. Your own canonical link in `<boink:head>` replaces it.
