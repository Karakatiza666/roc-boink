# 1. Fetch

A handler that needs the outside world takes a second parameter, the **context**. With it you can start a task that makes a request.

```html
<script lang="roc">
import core.Ctx
import core.Http

Model : { text : Str, state : [Idle, Loading, Failed] }

loaded : Try(Str, Http.Problem) -> (Model -> Model)
loaded = |res| |m|
	match res {
		Ok(text) => { text, state: Idle }
		Err(_) => { ..m, state: Failed }
	}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "nothing yet", state: Idle }
</script>

<main>
	<button onclick={|_, ctx| {
		state = Loading
		ctx.run!(Http.get("/message.txt").task(Http.as_text, loaded))
	}}>Fetch</button>
	<p>{text}</p>
	{#if state == Loading}<p>Loading...</p>{/if}
	{#if state == Failed}<p>The request failed.</p>{/if}
</main>
```

`Http.get(url)` is a request, a plain value. `.task(Http.as_text, reply)` turns it into a task: it sends the request and reads the body as text. Then `reply` gets the result, and gives back a function from the old model to the new one. It is the same `Model -> Model` shape as every handler, just delayed. That is why `loaded` has two pairs of bars: `|res| |m| ...` the outer function takes the result and the inner one takes the model. `ctx.run!` starts the task and returns at once, so the page does not freeze.

Notice the `!` in `run!`. In Roc a name that ends in `!` has an effect. That is how you can tell, from a handler's two parameters, that it does more than compute.

The result is a `Try(Str, Http.Problem)`: `Ok` has the text, and `Err` says why there is none (the request timed out, the network failed, or the server answered with a status outside 2xx).

`boink dev` serves the files in the lesson's `www` folder, so `/message.txt` works without a server of your own. The file is small and answers at once, so "Loading..." flashes by. In your own app, give the address of a real endpoint.

This page asks when you press a button. Data that a page needs as soon as it shows has a shorter form, a load: [Data, 1. Loads](../../data/01-loads).

## Try it

- Edit `www/message.txt` and press the button again.
- Ask for a file that does not exist, such as `/nope.txt`, and see which branch runs (a 404 is an error for `Http.as_text`).
- Replace `Http.as_text` with `Http.response` to get the whole response, and show its `status` in the page.

Next: [2. Storage](../02-storage)
