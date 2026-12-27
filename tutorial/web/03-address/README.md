# 3. Address

A web app has an address, and the address is part of its state. With one module, `Router`, you can read the address, change it and react when it changes.

```html
<boink:port name="boink.nav" on={|e| nav = arrived(nav, e)} />
<p>You are at {nav.url}</p>
<button onclick={|_, ctx| Router.push!(ctx, "/cats?sort=age")}>Cats</button>
```

`Router.push!(ctx, address)` changes the address bar without loading a new page, and adds a step to the browser history, so the Back button works. It does not write the model. Instead, the browser sends an event for every navigation, and the model follows that event.

`<boink:port name="boink.nav" on={...} />` is a **subscription**. It draws nothing. Whenever the app navigates, it runs this handler with the report of the browser. A button that calls `Router.push!`, the Back button and a link all reach this handler, so the app writes its address in one place. `Router.event` reads the report, and `Router.apply` updates `nav`. `nav` holds the address (`nav.url`) and the place in the history (`nav.at`), and `Router.can_back(nav)` tells whether there is a page to go back to.

To read the address once, at the start, call `ctx.current_url!(reply)` in `init!`. In the reply, pass the URL to `Router.start(url, 0)`.

To get routing, make the page follow `nav`. Use `{#match}` or `{#if}` to show what matches `Router.path(nav.url)`, and push a new address instead of switching a flag.

An app with several pages does not have to do this itself. A directory of routes does it. See [Routes, 1. Pages](../../routes/01-pages).

`Router.replace!` is like `push!` but adds no history step, which suits an address that follows a search box. `Router.go!(ctx, -1)` does what the Back button does. The query is typed. `Router.search(nav, Codec.form({}))` reads it as a record, and `Router.with_search` writes it.

## Try it

- Show only a heading when the path is `"/dogs"`: `{#if Router.path(nav.url) == "/dogs"}`.
- Swap `push!` for `replace!` and watch what Back does.

Next: [4. Keys](../04-keys)
