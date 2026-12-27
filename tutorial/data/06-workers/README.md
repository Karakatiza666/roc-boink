# 6. Workers

A task can wait without freezing the page, because waiting costs nothing. Computing is different. A handler that computes for two seconds stops the page for two seconds. A **worker** computes somewhere else while the page goes on.

`Primes.roc` has a slow function, and a job made from it:

```roc
job : Worker.Job(U64, U64)
job = Worker.job("primes", Codec.json({}), Codec.json({}), Primes.count)
```

A job is a pure function with a name. It runs in a worker of the browser, which shares nothing with the page. So the input and the answer travel as bytes, and the two codecs say how to write them. The job sees only its input: no model, no `io`.

The worker finds the job by its name, in a list that the app gives. That is why `app.roc` is not the same as in the other lessons. It imports `core.Worker` and `Primes`, and `main` has one more field, `jobs`:

```roc
main = App.{ init!, view, ops, jobs: [Worker.entry(Primes.job)] }
```

In `Page.boink`, a task asks for the job and waits for the answer:

```html
count! : U64, Io({}), Writer(Str) => Try({}, [Canceled])
count! = |limit, io, w| {
	match Worker.ask!(io, {}, Primes.job, limit) {
		Ok(count) => w.write!(|_| "${count.to_str()} primes")
		Err(Canceled) => return Err(Canceled)
		Err(e) => w.write!(|_| Worker.message(e))
	}
	Ok({})
}
```

The first button starts that task with `ctx.at(answer).latest!("count", ...)`: `at` names the place it writes, and `latest!` cancels the task of an earlier click, and its job too. The second button calls `Primes.count` in the handler.

Press "Count on a worker" and watch the ticks: they go on. Press "Count right here": the ticks stop, and nothing on the page answers until the count is done.

A job is worth it for work that you can feel. Starting a worker and moving the bytes also takes time.

A job forgets everything when it ends. A **service** is a job that stays: it keeps a state from one message to the next. The app lists it in `services` beside `jobs`, a task starts it with `Worker.open!`, sends it a message and waits for the answer with `Worker.call!`, and stops it with `Worker.close!`. This lesson does not need one. The guide has [jobs and services](../../../docs/GUIDE.md#a-job).

## Try it

- Give the job a limit: `{ timeout_ms: 500 }` in place of `{}` in `Worker.ask!`. The answer is "timed out". (On a very fast computer, raise `limit` in `init!`.)
- Add a Stop button. The job ends with the task:

```
<button onclick={|_, ctx| {
	ctx.cancel!("count")
	answer = "Stopped."
}}>Stop</button>
```

- Delete the `jobs` field from `main` in `app.roc` and press the first button. The worker cannot find the job, and the page says "lost: no jobs in main".

Next: [Templates, 1. Public script](../../templates/01-public-script)
