# 12. Pages

A desktop app with several screens can use the same file router as a web app. The directories under `routes/` are the pages. A window has no address bar and no Back button, so the app draws its own.

`routes/Layout.boink` surrounds every page:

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

boink reads the directories and generates two modules. `Route` is the list of your pages, and `Routes` is the app that shows the right one. So `app.roc` imports `Routes` instead of a `Page`.

A link to `Route.href(About)` opens that page in the same window. `Router.push!` does the same from a handler. In the layout, `route` is the current page and `nav` is the history. `Router.can_back(nav)` returns whether there is a page to go back to, and `Router.go!(ctx, -1)` goes there.

`routes/[...path]/Page.boink` is shown for an address that has no page.

A link to an `http`, `https` or `mailto` address, as in the About page, opens in the user's own browser or mail program.

The route lessons use the web platform and also cover parameters, layouts and guards. Start with [Routes, 1. Pages](../../routes/01-pages).

Run the app with `boink dev app.roc` in the lesson directory.

## Try it

- Add a link with `Route.href(Settings)` to the layout and read the error. Then add `routes/settings/Page.boink`.
- Use `Router.replace!` instead of `Router.push!` on the first page. The Back button then stays disabled.

Next: [13. Testing](../13-testing)
