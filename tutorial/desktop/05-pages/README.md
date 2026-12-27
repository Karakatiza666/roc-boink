# 5. Pages

A desktop app with several screens can use the same file router as a web app. The folders under `routes/` are the pages. A window has no address bar and no Back button, so the app draws its own.

`routes/Layout.boink` is around every page:

```html
<script lang="roc">
import core.Router
</script>

<div>
	<style>
		nav { display: flex; gap: 12px; align-items: center; }
		.active { font-weight: bold; }
	</style>
	<nav>
		<button disabled={!Router.can_back(nav)} onclick={|_, ctx| Router.go!(ctx, -1)}>Back</button>
		<a href={Route.href(Index)} class:active={route == Index}>Home</a>
		<a href={Route.href(About)} class:active={route == About}>About</a>
	</nav>
	<main>{@render children()}</main>
</div>
```

`routes/Page.boink` is the first page, and `routes/about/Page.boink` is the page `/about`:

```html
<section>
	<h1>Welcome</h1>
	<button onclick={|_, ctx| Router.push!(ctx, Route.href(About))}>About this app</button>
</section>
```

boink reads the folders and writes two modules: `Route`, the list of your pages, and `Routes`, the app that shows the right one. So `app.roc` imports `Routes` in place of a `Page`.

A link to `Route.href(About)` opens that page in the same window. `Router.push!` does the same from a handler. In the layout, `route` is the current page and `nav` is the history: `Router.can_back(nav)` says whether there is a page to go back to, and `Router.go!(ctx, -1)` goes there.

`routes/[...path]/Page.boink` is shown for an address that has no page.

A link to an `http`, `https` or `mailto` address, as in the About page, opens in the user's own browser or mail program.

The routes track starts from the web and goes further, with parameters, layouts and guards: [Routes, 1. Pages](../../routes/01-pages).

## Try it

- Add a link with `Route.href(Settings)` to the layout and read the error. Then add `routes/settings/Page.boink`.
- Use `Router.replace!` in place of `Router.push!` on the first page. What does Back do now?

Next: [6. A release build](../06-release)
