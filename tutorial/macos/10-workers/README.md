# 10. Work in the background

Handlers and tasks run on the main thread, so a long computation blocks the window. A **worker** runs a pure function on another thread.

```roc
count! : Io(Model) => Try({}, [Canceled])
count! = |io| {
	match Worker.ask!(io, { name: "primes" }, count_primes, limit) {
		Ok(n) => io.write!(|m| { ..m, counting: Bool.False, result: "${n.to_str()} primes below ${limit.to_str()}" })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, counting: Bool.False, result: Worker.describe(e) })
	}
	Ok({})
}
```

`limit` is `10_000_000` in the script. `Worker.ask!` runs `count_primes(limit)` on a worker and waits for the answer. `name` labels the job. `io.write!` changes the model from a task. `Worker` comes from the platform, with `import pf.Worker`.

```html
	<button onclick={|_, ctx| {
		counting = Bool.True
		result = "Counting…"
		ctx.latest!("primes", count!)
	}}>Count primes</button>
	<text>{result}</text>
	<progress indeterminate value={if counting "1" else "0"} />
	<button onclick={|_| clicks = clicks + 1}>Clicked {clicks} times</button>
```

`ctx.latest!` starts the task and cancels the earlier task with the same name. `<progress indeterminate>` is a busy bar: `"1"` moves it and `"0"` stops it. The last button shows that the window still handles clicks during the count.

A job gets all its data as the input, because it cannot read the model or call effects. Do not give it a view or another value with a recursive type or a `Box`. [Workers](../../../site/content/macos/workers.md) explains the limits.

## Try it

- Click "Count primes", then click the other button during the count.
- Change `limit` to `30_000_000` for a longer count.

Next: [11. Testing](../11-testing)
