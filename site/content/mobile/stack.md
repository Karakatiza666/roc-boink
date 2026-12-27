---
description: "A routed phone app shows one screen at a time with the native stack: push, the bar, Back and drafts, on Android and iOS."
---

A phone app with a `routes/` directory is a stack of screens. Each directory is a URL and its `Page.boink` is a screen, as in [routing](/docs/boink/routing). Nothing else is needed. The stack is Android's own or UIKit's navigation controller, with the system transitions.

<!-- not checked: a page of a routed app, not a whole app -->

```boink routes/Page.boink
<script lang="roc">
import core.Router
import Route
</script>

<column spacing={8} padding={All(16)}>
	<boink:title>Notes</boink:title>
	<button onclick={|_, ctx| Router.push!(ctx, Route.href(NotesId({ id: 1 })))}>Open note 1</button>
</column>
```

`NotesId` is the route of `routes/notes/[id=U64]/Page.boink`. `Router.push!` puts a new screen on top. The screens below stay mounted. When you go back, they are as you left them, with their state and their tasks. A push of the URL that is already on top does nothing.

## The bar

A screen has a bar, but the first screen has none when it has no title and no bar buttons. The title of the bar is the [`<boink:title>`](/docs/boink/boink-title) of the page, and every screen but the first has a Back arrow. You can add to the bar with `<bar>`, anywhere in the page:

```boink Posts.boink
<script lang="roc">
import core.Ctx

Model : { shown : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { shown: 1 }
</script>

<column>
	<boink:title>Posts</boink:title>
	<bar size={Large}>
		<button onclick={|_| shown = 0}>Clear</button>
	</bar>
</column>
```

`size={Large}` gives the large title bar, and `<bar hidden />` removes the bar.

## Back

| | Android | iOS |
|---|---|---|
| The Back arrow of the bar | Yes | Yes |
| System Back | Key, button or gesture | None |
| Swipe | The back gesture, which shows the page below while the finger moves | From the left edge |
| Several screens at once | | A long press of the Back button |

Back is `Router.go!(ctx, -1)`. On the first screen, Back leaves the app.

## Keep a draft

[`<boink:leave>`](/docs/boink/boink-leave) holds a Back that would remove a page with unsaved work. The page then shows its own question, often a [dialog](/docs/mobile/elements#dialogs), and answers with `Router.proceed!` or `Router.stay!`. A push over such a page is not held, because the page stays below. The first screen can never refuse to leave, so keep its draft in [`<boink:persist>`](/docs/boink/boink-persist).

## When the system ends the app

Android can end an app in the background. It then comes back with the same stack of URLs. iOS starts again at the first page. In both cases, page state comes from `init`, so keep what must last in [storage](/docs/boink/storage).

## Layouts

The root layout is mounted once, around the stack. Keep it small. Layouts below it are mounted in each screen and share their state.
