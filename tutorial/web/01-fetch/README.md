# 1. Fetch

A handler that needs the outside world takes a second parameter, the **context**. With it you can ask the browser to make a request.

```html
loaded : Try(Ctx.Response, Ctx.HttpErr) -> (Model -> Model)
loaded = |res| |m|
	match res {
		Ok(r) => { text: Str.from_utf8_lossy(r.body), state: Idle }
		Err(_) => { ..m, state: Failed }
	}

<button onclick={|_, ctx| {
	state = Loading
	ctx.get!("/after/500", loaded)
}}>Fetch</button>
```

(`loaded` lives in the first `<script>`; see `Page.boink` for the whole file.)

`ctx.get!(url, reply)` sends a GET request and returns at once. The page does not freeze. When the response arrives, Boink calls `reply` with the result, and `reply` gives back a function from the old model to the new one. It is the same `Model -> Model` shape as every handler, just delayed.

Notice the `!` in `get!`. In Roc a name that ends in `!` has an effect. That is how you can tell, from a handler's two parameters, that it does more than compute.

`boink dev` answers `/after/500` after half a second, so you can try this without a server. In your own app, give the address of a real endpoint.

## Try it

- Change `500` to `3000` and watch the loading message.
- Ask for an address that does not exist and see which branch runs (a 404 is still a response; look at `r.status`).
- Show `r.status` in the page.

Next: [2. Storage](../02-storage)
