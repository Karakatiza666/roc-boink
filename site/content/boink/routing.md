---
description: "Routes from files: pages, layouts, typed parameters, typed links and guards."
---

A `routes/` directory next to `app.roc` is the route tree. Boink reads it and writes a typed `Route` module and the router. Make a routed app with `boink new my-app --routes`; add `--platform=blitz` or `--platform=dvui` for a desktop app.

```
app.roc
routes/
  Layout.boink               the root layout
  Page.boink                 /             -> Index
  about/Page.boink           /about        -> About
  posts/[id=U64]/Page.boink  /posts/42     -> PostsId({ id : U64 })
  [...path]/Page.boink       anything else -> Path({ path : List(Str) })
```

`Page.boink` is a URL. `Layout.boink` wraps what is below it and shows the page with `{@render children()}`. Any other file in `routes/` is the error `ROUTE FILE`.

| Directory | Matches |
|---|---|
| `about/` | The text `about` |
| `[slug]/` | Any segment, as a `Str` |
| `[id=U64]/` | A segment of a type: an integer, or a type with `from_str` and `to_str` |
| `[[lang]]/` | An optional segment |
| `[...rest]/` | The rest of the path, as a `List(Str)` |
| `(group)/` | No segment: only a place for a layout |

A fixed segment wins over a typed one, then `Str`, optional and rest. A root `[...path]` page is the not-found page. Without one, boink warns `ROUTE FALLBACK`.

## A layout and a page

<!-- not checked: a route file; checked in a routed app -->

```boink routes/Layout.boink
<script lang="roc">
Model : { user : Str }

init : Str -> Model
init = |_flags| { user: "" }
</script>

<div>
	<nav>
		<a href={Route.href(Index)}>Home</a>
		<a href={Route.href(PostsId({ id: 1 }))} class:active={route == PostsId({ id: 1 })}>Post 1</a>
	</nav>
	{@render children()}
</div>
```

<!-- not checked: a route file; checked in a routed app -->

```boink routes/posts/[id=U64]/Page.boink
<script lang="roc">
Model : { likes : U64 }

init : { id : U64 } -> Model
init = |_params| { likes: 0 }
</script>

<article>
	<boink:title>Post {params.id}</boink:title>
	<button onclick={|_| likes = likes + 1}>Like ({likes})</button>
	<p>Signed in as {root.user}</p>
	<a href={Route.href(PostsId({ id: params.id + 1 }))}>Next post</a>
	<button onclick={|_, ctx| Router.push!(ctx, Route.href(Index))}>Home</button>
</article>
```

A page sees these names with no import:

| Name | What |
|---|---|
| The fields of its `Model` | The state of the page. `init` runs when the route becomes this page, or its parameters change |
| `params` | The parameters, typed |
| `route` | The current `Route` |
| `nav` | The history: `nav.url`, `Router.can_back(nav)`, `Router.search(nav, codec)` |
| `root`, `posts`, ... | The `Model` of each layout above. A layout's state lasts as long as the app |

To load data for a page, use [`{#await}`](/docs/boink/await) or a [load](/docs/boink/loads) declared on a cache of a layout. Leaving the page cancels its tasks; start work that must finish with `ctx.root()`.

## Typed links and moving

`Route.href(route)` gives the URL of a route, and `Route.parse(url)` reads one. A link to a page that does not exist, or with a parameter of the wrong type, is a type error. `Router.push!`, `replace!`, `go!` and `reset!` move from a handler or a task.

To read the query as a typed record, use `Router.search(nav, Codec.form({}))`. `Router.with_search(href, codec, record)` writes it. A change of the query keeps the state of the page.

## Guards

A page can have a `guard`. The router checks it again after every write that it reads, so a log out on a guarded page leaves the page at once.

```roc
guard : {}, { root : RoutesLayout.Model } -> [Show, Redirect(Route)]
guard = |_params, layouts| if layouts.root.user == "" Redirect(Login) else Show
```

The first argument is `params`; the second holds the layouts above. To hold a move until the user agrees, such as with unsaved text, use [`<boink:leave>`](/docs/boink/boink-leave).

## Per platform

Routes work on the web, Blitz, DVUI, macOS, Android and iOS. Web and Blitz, Android and iOS, DVUI and macOS have different elements, so an app for more than one of these groups has one directory per group, each with its own `routes/`, and shares Roc modules.

See [Routing on the web](/docs/web/routing), [deploying routes](/docs/web/deploy) and [static export](/docs/web/static-export), and [routes in a DVUI window](/docs/dvui/routes).
