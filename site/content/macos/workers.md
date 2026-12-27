---
description: "Run a long computation on a background thread of a macOS app, so the window stays responsive."
---

Your handlers and tasks run on the main thread, so a long computation stops the window. A **worker** runs a pure function on another thread. A task asks for it and waits.

macOS has two ways:

| Way | Use it when |
|---|---|
| [`core.Worker`](/docs/boink/gpu) | The same code must run on other platforms. The jobs have names and are listed in `main`, and they get bytes |
| `pf.Worker` | The app is for macOS. A job is any pure function and its input |

```boink Sum.boink
<script lang="roc">
import core.Io
import pf.Worker

Model : { result : Str }

sum : U64 -> U64
sum = |n| (0.U64).until(n).fold(0, |acc, i| (acc + i) % 1_000_000_007)

sum! : Io(Model) => Try({}, [Canceled])
sum! = |io| {
	match Worker.ask!(io, { name: "sum", timeout_ms: 5000 }, sum, 100_000_000) {
		Ok(n) => io.write!(|m| { ..m, result: n.to_str() })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, result: Str.inspect(e) })
	}
	Ok({})
}

init! = |_args, _ctx| { result: "" }
</script>

<vstack spacing={8} padding={All(16)}>
	<button onclick={|_, ctx| ctx.latest!("sum", sum!)}>Sum</button>
	<text>{result}</text>
</vstack>
```

| Call | What it does |
|---|---|
| `Worker.ask!(io, spec, f, input)` | Runs `f(input)` and waits |
| `Worker.submit!` and `Worker.await!` | Start several jobs, then wait for each |

A job that fails gives `Timeout`, `Lost(message)`, `Refused` or `Canceled`. When the task is canceled, its jobs are canceled too: a waiting job never starts, and a running one stops at its next allocation. With `on_cancel: Finish` it runs to its end and its answer is dropped.

## Limits of `pf.Worker`

- The function is pure: it cannot call effects or read the model. Give it what it needs as the input.
- Do not give a job a value with a recursive type or a `Box`, such as a view or a template, also not as a captured value.
- A stopped or crashed job keeps its memory.
- In speed and size builds the Roc compiler can count the references of values that cross to a worker without atomic operations. No crash from this has been seen.

The number of threads is the number of cores less one, from 1 to 16. The variable `BOINK_WORKERS` sets it.
