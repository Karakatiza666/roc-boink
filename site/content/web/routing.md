---
description: "Use routing in the browser, with links, history, scroll, the base path and hash URLs."
---

[Routing](/docs/boink/routing) explains the `routes/` directory, pages, layouts, guards and typed links. This page describes what the browser adds.

## Links

In a routed app, a click on an `<a href>` moves to the page without loading the site again. The browser handles the click itself when:

- the link goes to another origin
- it has `target`, `download` or `rel="external"`
- a modifier key is down, or it is the middle button
- it is only a `#fragment` of the open page
- your own handler has used `|prevent`

```boink Links.boink
<script lang="roc">
import core.Ctx
import core.Router

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}
</script>

<nav>
	<a href="/about">About</a>
	<a href="/about" target="_blank">About in a new tab</a>
	<button onclick={|_, ctx| Router.push!(ctx, "/about")}>About</button>
</nav>
```

In a routed app, write `href={Route.href(About)}`: a link to a page that does not exist is then an error, and the base path is added.

`Router.push!` adds a step to the history, `Router.replace!` does not, and `Router.load!` makes the browser load a URL.

## Scroll, focus and title

A new page starts at the top, or at its `#fragment`. Back and Forward restore the old position, also after a reload. For a box that scrolls on its own, such as a sidebar, add `data-boink-scroll="name"` to keep its position too.

After a change of page, the focus goes to the first element with `autofocus`, else to the app's root. Screen readers then announce the new [title](/docs/boink/boink-title).

## Leaving with unsaved work

[`<boink:leave>`](/docs/boink/boink-leave) holds a navigation inside the app, so that you can ask the user first. When the user closes the tab, reloads or goes to another site, the browser shows its own dialog, and you cannot change its text.

## Base path

When the app is served under a path, set it in `Build.roc`:

```roc Build.roc
build : Build
build = Build.{ web: Web.site("dist").base("/docs") }
```

## Hash URLs

By default URLs look like `/posts/3`, and the web host must answer them. See [Deploying routes](/docs/web/deploy). `.urls(Hash)` makes them `#/posts/3`, so one `index.html` answers every route and the web host needs no rule. A base path is not used with hash URLs (warning `WEB BASE HASH`).

```roc Build.roc
build : Build
build = Build.{ web: Web.site("dist").urls(Hash) }
```
