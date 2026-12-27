# 4. Context

This lesson shows handlers with effects, such as waiting, logging and network requests. A handler that has effects takes a second parameter, the **context**.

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

You can choose another name than `ctx`. The handler must have two parameters: the event, then the context. The context has the effects, and the name of every effect ends in `!`, which is how Roc marks a function with effects.

`ctx.log!` prints a line to the browser console. `ctx.after!(1500, f)` waits 1.5 seconds and then applies `f` to the model as it is at that time. The function `f` is another `Model -> Model`, so even a delayed change goes through the model and nothing else.

So there are two kinds of handler. A handler with one parameter, `|_| ...`, is pure and only computes. A handler with two parameters, `|_, ctx| ...`, may also request effects. Boink treats them differently, and that makes the pure ones easy to test.

## Try it

- Click Start, then click Log while it waits. The log line appears at once, and "Done" still appears later.
- Change the 1500. Add a third button that writes `status = "Ready"`, and click it during the wait. What does "Done" do to it?

Next: [5. Inputs](../05-inputs)
