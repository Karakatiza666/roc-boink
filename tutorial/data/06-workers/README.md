# 6. Workers

This lesson moves slow work to a worker, so that the page does not stop. A task can wait without freezing the page, because waiting costs nothing. Computing is different. A handler that computes for two seconds stops the page for two seconds. A **worker** computes apart from the page, so the page continues to run.

`Primes.roc` has a slow function, and a job made from it:

```roc
job : Worker.Job(U64, U64)
job = Worker.job("primes", Codec.json({}), Codec.json({}), Primes.count)
```

A job is a pure function with a name. It runs in a worker of the browser, which shares nothing with the page. So the input and the answer are sent as bytes, and the two codecs define how to write them. The job gets only its input. It has no model and no `io`.

The worker finds the job by its name, in a list that the app gives. That is why `app.roc` is not the same as in the other lessons. It imports `core.Worker` and `Primes`, and `main` has one more field, `jobs`:

```roc
main = App.{ init!, view, ops, jobs: [Worker.entry(Primes.job)] }
```

In `Page.boink`, a task requests the job and waits for the answer:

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

The first button starts that task with `ctx.at(answer).latest!("count", ...)`. `at` names the place that the task writes, and `latest!` cancels the task of an earlier click and also its job. The second button calls `Primes.count` in the handler.

Press "Count on a worker" and watch the ticks. They continue. Then press "Count right here". The ticks stop, and nothing on the page responds until the count is done.

A job is useful for work that is slow enough to notice. Starting a worker and sending the bytes also takes time.

A job keeps no state after it ends. A **service** is a job that stays. It keeps a state from one message to the next. The app lists it in `services` beside `jobs`. A task starts it with `Worker.open!`, sends it a message and waits for the answer with `Worker.call!`, and stops it with `Worker.close!`. This lesson does not need one. The guide has [jobs and services](../../../docs/GUIDE.md#a-job).

## Try it

- Give the job a time limit. In `Worker.ask!`, use `{ timeout_ms: 500 }` instead of `{}`. The answer is "timed out". (On a fast computer, raise `limit` in `init!`.)
- Add a Stop button. When you cancel the task, its job ends too:

```
<button onclick={|_, ctx| {
	ctx.cancel!("count")
	answer = "Stopped."
}}>Stop</button>
```

- Delete the `jobs` field from `main` in `app.roc` and press the first button. The worker cannot find the job, and the page shows "lost: no jobs in main".

Next: [Templates, 1. Public script](../../templates/01-public-script)
