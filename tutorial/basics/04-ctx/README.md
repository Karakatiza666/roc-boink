# 4. Context

Some things are not just "compute the next model": waiting, logging, talking to the network. A handler that needs one of these takes a second parameter, the **context**.

```html
<main>
	<p>{status}</p>
	<button onclick={|_, ctx| {
		status = "Working..."
		ctx.after!(1500, |m| { ..m, status: "Done" })
	}}>Start</button>
	<button onclick={|_, ctx| {
		shown = shown + 1
		ctx.log!("shown ${shown.to_str()} times")
	}}>Log</button>
</main>
```

The name `ctx` is yours to pick. What matters is that the handler has two parameters: the event, then the context. The context has the effects, and every effect ends in `!`, which is Roc's mark for "this does something to the world".

`ctx.log!` prints a line to the browser console. `ctx.after!(1500, f)` waits 1.5 seconds and then applies `f` to the model as it is by then. That last part is important: `f` is another `Model -> Model`, so even a delayed change goes through the model and nothing else.

So there are two kinds of handler. One parameter, `|_| ...`, is pure and only computes. Two parameters, `|_, ctx| ...`, may also ask for effects. Boink treats them differently, and that makes the pure ones easy to test.

## Try it

- Click Start, then click Log while it waits. The log works at once, and "Done" still arrives.
- Change the 1500. Add a third button that writes `status = "Ready"`, and click it during the wait. What does "Done" do to it?

Next: [5. Inputs](../05-inputs)
