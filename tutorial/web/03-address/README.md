# 3. Address

A web app lives at an address, and the address is part of its state. Boink lets you read it, change it, and hear about changes, with one module, `Router`.

```html
<boink:port name="boink.nav" on={|e| nav = arrived(nav, e)} />
<p>You are at {nav.url}</p>
<button onclick={|_, ctx| Router.push!(ctx, "/cats?sort=age")}>Cats</button>
```

`Router.push!(ctx, address)` changes the address bar without loading a new page, and adds a step to the browser history, so the Back button works. It does not write the model: the browser answers every navigation with an event, and the model follows it.

`<boink:port name="boink.nav" on={...} />` is a **subscription**. It is not drawn. It says: whenever the app navigates, run this handler with the browser's report. A click on your own `Router.push!`, the Back button and a link all arrive the same way, so the app writes its address in one place. `Router.event` reads the report, and `Router.apply` moves `nav`, which holds the address (`nav.url`), the place in the history (`nav.at`) and `Router.can_back(nav)`.

To read the address once, at the start, ask the context in `init!`: `ctx.current_url!(reply)`, and give it to `Router.start(url, 0)`.

Keep `nav` and the page in step, and you get routing: write the page that matches `Router.path(nav.url)` with `{#match}` or `{#if}`, and push a new address instead of switching a flag.

An app with several pages does not have to write this itself. A folder of routes does it: [Routes, 1. Pages](../../routes/01-pages).

`Router.replace!` is like `push!` but adds no history step, which suits an address that follows a search box. `Router.go!(ctx, -1)` is Back. The query is typed: `Router.search(nav, Codec.form({}))` reads it as a record, and `Router.with_search` writes it.

## Try it

- Show only a heading when the path is `"/dogs"`: `{#if Router.path(nav.url) == "/dogs"}`.
- Swap `push!` for `replace!` and watch what Back does.

Next: [4. Keys](../04-keys)
