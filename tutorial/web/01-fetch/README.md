# 1. Fetch

A handler that needs the outside world takes a second parameter, the **context**. With it you can ask the browser to make a request.

```html
<script lang="roc">
import core.Ctx

Model : { text : Str, state : [Idle, Loading, Failed] }

loaded : Try(Ctx.Response, Ctx.HttpErr) -> (Model -> Model)
loaded = |res| |m|
	match res {
		Ok(r) => { text: Str.from_utf8_lossy(r.body), state: Idle }
		Err(_) => { ..m, state: Failed }
	}
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "nothing yet", state: Idle }
</script>

<main>
	<button onclick={|_, ctx| {
		state = Loading
		ctx.get!("/message.txt", loaded)
	}}>Fetch</button>
	<p>{text}</p>
	{#if state == Loading}<p>Loading...</p>{/if}
	{#if state == Failed}<p>The request failed.</p>{/if}
</main>
```

`ctx.get!(url, reply)` sends a GET request and returns at once. The page does not freeze. When the response arrives, Boink calls `reply` with the result, and `reply` gives back a function from the old model to the new one. It is the same `Model -> Model` shape as every handler, just delayed. That is why `loaded` has two pairs of bars: `|res| |m| ...` the outer function takes the response and the inner one takes the model.

Notice the `!` in `get!`. In Roc a name that ends in `!` has an effect. That is how you can tell, from a handler's two parameters, that it does more than compute.

`boink dev` serves the files in the lesson's `www` folder, so `/message.txt` works without a server of your own. The file is small and answers at once, so "Loading..." flashes by. In your own app, give the address of a real endpoint.

## Try it

- Edit `www/message.txt` and press the button again.
- Ask for an address that does not exist and see which branch runs (a 404 is still a response; look at `r.status`).
- Show `r.status` in the page.

Next: [2. Storage](../02-storage)
