---
description: "Make routes from files, with pages, layouts, typed parameters, typed links and guards."
---

A `routes/` directory next to `app.roc` (`src/routes/`) is the route tree. A `routes/` with no file, or with hidden files such as `.gitkeep` only, is not one. boink reads it and writes a typed `Route` module and the router. Make a routed app with `boink new my-app --routes`. Add `--platform=blitz` or `--platform=dvui` for a desktop app.

```
src/app.roc
src/routes/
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
| `(group)/` | No segment. It is only a place for a layout |

When several routes match, the order of priority is: a fixed segment, a typed segment, `Str`, optional, rest. A root `[...path]` page is the not-found page. Without one, boink warns `ROUTE FALLBACK`.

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

A page can use these names with no import:

| Name | What |
|---|---|
| The fields of its `Model` | The state of the page. `init` runs when the route becomes this page, or its parameters change |
| `params` | The parameters, typed |
| `route` | The current `Route` |
| `nav` | The history: `nav.url`, `Router.can_back(nav)`, `Router.search(nav, codec)` |
| `root`, `posts`, ... | The `Model` of each layout above. A layout's state lasts as long as the app |

To load data for a page, use [`{#await}`](/docs/boink/await) or a [load](/docs/boink/loads) declared on a cache of a layout. When the user leaves the page, its tasks are canceled. Use `ctx.root()` to start work that must finish.

A task of a page or a layout takes `Io({})` and a [writer](/docs/boink/tasks#start-a-task) for what it changes: `ctx.at(likes).run!(|io, w| save!(io, w))`. The `ctx` belongs to the whole app, so `Io(Model)` there is an error.

## Typed links and moving

`Route.href(route)` gives the URL of a route, and `Route.parse(url)` reads one. A link to a page that does not exist, or with a parameter of the wrong type, is a type error. `Router.push!`, `replace!`, `go!` and `reset!` change the route from a handler or a task.

To read the query as a typed record, use `Router.search(nav, Codec.form({}))`. `Router.with_search(href, codec, record)` writes it. A change of the query keeps the state of the page.

## Guards

A page can have a `guard`. The router checks the guard again after every write to a value that the guard reads. So when the user logs out on a guarded page, the app leaves the page at once.

```roc
guard : {}, { root : RoutesLayout.Model } -> [Show, Redirect(Route)]
guard = |_params, layouts| if layouts.root.user == "" Redirect(Login) else Show
```

The first argument is `params`, and the second contains the layouts above. To hold a route change until the user agrees, for example when there is unsaved text, use [`<boink:leave>`](/docs/boink/boink-leave).

## Per platform

Routes work on the web, Blitz, DVUI, macOS, Android and iOS. Three groups of platforms have different elements: web and Blitz, Android and iOS, and DVUI and macOS. So an app for more than one of these groups has one directory per group, each with its own `routes/`, and shares Roc modules.

| Platform | What it adds |
|---|---|
| Web | [URLs and history](/docs/web/routing) of the browser, [deploying routes](/docs/web/deploy) and [static export](/docs/web/static-export) |
| Blitz | No address bar. The app draws its own Back button |
| DVUI | [Routes in a window](/docs/dvui/routes) |
| macOS | Cmd+[ and Cmd+] go back and forward. `boink new --routes` does not write a macOS app |
| Android, iOS | [Native stack and Back](/docs/mobile/stack) |
