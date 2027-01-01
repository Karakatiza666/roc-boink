---
description: "Run a long computation on a background thread of a macOS app, so the window stays responsive."
---

Your handlers and tasks run on the main thread, so the window does not respond during a long computation. A **worker** runs a pure function on another thread. A task starts it and waits for the result.

macOS has two ways to use a worker:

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

A job that fails gives `Timeout`, `Lost(message)`, `Refused` or `Canceled`. When the task is canceled, its jobs are canceled too. A waiting job never starts, and a running job stops at its next allocation. With `on_cancel: Finish`, a running job continues to its end and its answer is dropped.

## Streams and file folds

`core.Worker` gives work that takes a long time in parts, and reads a picked file off the main thread. Both are [services](/docs/boink/gpu), so the same code runs on the web, macOS, iOS, Android, DVUI and Blitz.

A **stream** is a service that gives one item for each request. `Worker.unfold` takes a first state from the input, and a step. The step gives the next part and the next state:

| Step result | Meaning |
|---|---|
| `Item(a, state)` | One item |
| `Items(list, state)` | Several items in one answer |
| `Progress({ done, total }, state)` | How much of the work is done |
| `End` | No more items |

```roc
lines : Worker.Unfold(Str, U64)
lines = Worker.unfold("lines", Codec.msgpack({}), Codec.msgpack({}), |text| text.split_on("\n"), |rest|
	match rest {
		[] => End
		[first, .. as more] => Item(first.count_utf8_bytes(), more)
	})

main = App.{ init!, view, ops, services: [Worker.stream_service(lines)] }
```

In a task, `stream!` asks for each part until `End`:

```roc
Worker.stream!(io, {}, lines, text, |event, io2| {
	match event {
		Item(n) => io2.write!(|m| { ..m, total: m.total + n })
		Progress(_) => {}
	}
	Ok({})
})?
```

The stream closes its service at the end, also when the task is canceled. `timeout_ms` in the second argument limits the whole stream. The time is checked between two parts, so it does not stop a step that never ends.

`Worker.fold_file!(io, {}, service, file_id, start)` reads a picked file in pieces of 1 MiB and sends each piece to a service as one message. Then it sends an empty message, and gives the answer to that one:

```roc
size : Worker.Service
size = Worker.service("size", |_| Ok(0), |n, piece|
	if (piece.is_empty()) (n, n.to_str().to_utf8()) else (n + piece.len(), []))

bytes = Worker.fold_file!(io, {}, size, file.id, [])?
```

## Memory of a job

Each `core.Worker` job and each service has a heap of its own. All of its memory goes back when the job ends, also when it is stopped or crashes. A job's answer keeps its memory until the answer is freed.

`memory_mib` in the spec limits that memory, in MiB. Past the limit the job or the service is lost with `Lost("memory limit")`. Give a spec to a service with `Worker.open_with!`. `Worker.stream!` and `Worker.fold_file!` give their spec to the service they open.

```roc
match Worker.ask!(io, { memory_mib: 64 }, render, scene) {
	Err(Lost(why)) => io.write!(|m| { ..m, status: why })
	_ => {}
}

port = Worker.open_with!(io, { memory_mib: 256 }, cache, [])?
```

| Platform | `memory_mib` | Memory of a stopped or crashed job |
|---|---|---|
| macOS, iOS, Android, DVUI | the limit | goes back at once |
| Web | no effect | goes with its Web Worker |
| Blitz | no effect | stays until the app ends |

The heap takes memory in parts of 64 KiB, so a small limit counts at least 64 KiB for each kind of block that the job uses. Fork lanes use the shared heap, so the chunks of a fork do not count toward the limit of their service.

## Finish on quit

A quit stops the workers. `on_quit: Finish` in the spec makes the quit wait for the job. Both `core.Worker` and `pf.Worker` have it.

```roc
result = Worker.ask!(io, { name: "index", on_quit: Finish }, build_index, documents)
```

| State at the quit | What happens |
|---|---|
| No `Finish` work | The app ends at once |
| A `Finish` job waits or runs | The app ends when the job ends. A canceled job with `on_cancel: Finish` counts too |
| A service opened with `on_quit: Finish` | The app ends when the service is closed. Give the spec to `Worker.open_with!`, `stream!` or `fold_file!` |
| The work takes more than 2 s | An alert "Finishing work" shows a "Quit Now" button. The app stays usable |

The windows ask about unsaved changes first. When the job ends, its task continues until its next wait. The quit does not wait for that next wait, such as a file write after the job. `boink dev` does not wait when it replaces the app.

| Platform | `on_quit: Finish` |
|---|---|
| macOS | the quit waits |
| Web | no effect (a page cannot hold its unload) |
| iOS, Android, DVUI, Blitz | no effect |

## Limits of `pf.Worker`

- The function is pure, so it cannot call effects or read the model. Give it what it needs as the input.
- Do not give a job a value with a recursive type or a `Box`, such as a view or a template. This also applies to captured values.
- A stopped or crashed job keeps its memory, and it has no memory limit. `core.Worker` jobs do not have these limits.
- In speed and size builds the Roc compiler can count the references of values that go to a worker without atomic operations. No crash from this has been seen.

The number of threads is the number of cores minus one, from 1 to 16. The variable `BOINK_WORKERS` sets it.

To practice this in a small app, do the lesson [Work in the background](/tutorial/macos/workers).
