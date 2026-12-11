# 3. Address

A web app lives at an address, and the address is part of its state. Boink lets you read it, change it, and hear about changes.

```html
<boink:url on={|e| url = e} />
<p>You are at {url}</p>
<button onclick={|_, ctx| {
	url = "/cats?sort=age"
	ctx.push_url!(url)
}}>Cats</button>
```

`ctx.push_url!(address)` changes the address bar without loading a new page, and adds a step to the browser history, so the Back button works. It does not touch the model, so the handler also writes `url`.

`<boink:url on={...} />` is a **subscription**. It is not drawn. It says: whenever the user moves through the history, run this handler with the new address. Press Back and the text follows.

To read the address once, at the start, ask the context in `init!`: `ctx.current_url!(reply)`.

Keep the address and the model in step, and you get routing: write the page that matches `url` with `{#match}` or `{#if}`, and push a new address instead of switching a flag.

`ctx.replace_url!` is like `push_url!` but adds no history step, which suits an address that follows a search box.

## Try it

- Show only a heading when `url` starts with `"/dogs"`: `{#if url.starts_with("/dogs")}`.
- Swap `push_url!` for `replace_url!` and watch what Back does.

Next: [4. Keys](../04-keys)
