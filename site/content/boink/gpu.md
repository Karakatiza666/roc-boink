---
description: "Run work off the UI thread with core.Worker jobs and services, and run compute kernels on the GPU with GpuDevice."
---

A long computation blocks the app. `core.Worker` runs a pure Roc function on another thread (on the web, in a web worker), and `core.GpuDevice` runs kernels on the graphics card. Both are called from a [task](/docs/boink/tasks).

## A job

A **job** is a pure function with a name. Its input and answer are sent as bytes, so you give a codec for each:

```roc Primes.roc
import core.Codec
import core.Worker

Primes :: [].{
	count : U64 -> U64
	count = |n| {
		var $count = 0.U64
		var $i = 2.U64
		while $i < n {
			var $d = 2.U64
			while $d * $d <= $i and $i % $d != 0 {
				$d = $d + 1
			}
			if $d * $d > $i {
				$count = $count + 1
			}
			$i = $i + 1
		}
		$count
	}

	job : Worker.Job(U64, U64)
	job = Worker.job("primes", Codec.json({}), Codec.json({}), Primes.count)
}
```

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.Io
import core.Worker
import core.Writer
import Primes

Model : { answer : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { answer: "" }

count! : Io({}), Writer(Str) => Try({}, [Canceled])
count! = |io, w| {
	match Worker.ask!(io, {}, Primes.job, 100_000) {
		Ok(n) => w.write!(|_| "${n.to_str()} primes")
		Err(Canceled) => return Err(Canceled)
		Err(e) => w.write!(|_| Worker.message(e))
	}
	Ok({})
}
</script>

<main>
	<button onclick={|_, ctx| ctx.at(answer).latest!("count", count!)}>Count</button>
	<p>{answer}</p>
</main>
```

List the job in `app.roc`, so that a worker can find it:

```roc
main = App.{ init!, view, ops, jobs: [Worker.entry(Primes.job)] }
```

A job reads only its input. It has no model and no effects. It is canceled with its task. With `Worker.submit!` and `Worker.await!`, you start a job now and wait for it later. A spec such as `{ timeout_ms: 5000 }` instead of `{}` stops a job that runs too long.

## A service

A **service** is a job that keeps a state between messages. `Worker.service(name, start, step)` makes one, and the app lists it in `main.services`.

| Call | Does |
|---|---|
| `Worker.open!(io, service, bytes)` | Starts it and gives a `Worker.Port` |
| `Worker.call!(io, port, bytes)` | Sends one message and waits for the answer |
| `Worker.close!(io, port)` | Stops it |

A service runs until `close!` or the end of the app. It does not stop with the task that opened it.

To use all the cores for one message, make the service with `Worker.forking(name, start, step, kernels)`. A step then gives `Done(state, answer)`, or a `Fork`: chunks of bytes, the name of a **kernel** that runs on each chunk, and a `join` that gets the results in order.

```roc
squares : Worker.Kernel
squares = Worker.kernel("squares", |_consts| {}, |ctx, _shared, chunk| (ctx, sum_of_squares(chunk)))

step : U64, List(U8) -> Worker.Turn(U64)
step = |total, msg| Fork({
	kernel: "squares", stamp: 0, consts: [], shared: [], chunks: split(msg), state: total,
	join: |t, { results, shared: _ }| add_up(t, results),
})

summer : Worker.Service
summer = Worker.forking("summer", |_| Ok(0), step, [squares])
```

`sum_of_squares`, `split` and `add_up` are functions of your own. Make the split depend only on the state and the message, never on the number of cores, so that every host gives the same result. `Worker.run_turn` runs a turn in an `expect`, with no host.

## Streams, files, memory and quit

| Part | What it does | Where |
|---|---|---|
| `Worker.unfold(name, in, out, start, step)` and `Worker.stream!` | A service that gives one item for each ask, with progress, until `End` | All hosts |
| `Worker.fold_file!(io, spec, service, file, start)` | Sends a picked file to a service in pieces of 1 MiB | All hosts |
| `memory_mib` in the spec | Past this memory the job or the service is lost with `Lost("memory limit")`. `Worker.open_with!(io, spec, service, start)` gives a spec to a service | macOS, iOS, Android, DVUI. No effect on the web and Blitz |
| `on_quit: Finish` in the spec | A quit waits until the job ends or the service closes | macOS. No effect on the other hosts |

The [macOS workers](/docs/macos/workers#streams-and-file-folds) page shows examples of each.

## The GPU

`GpuDevice.open!(io)` gives the device. You write kernels as WGSL text, or as Roc functions that the `wgsl` package translates at build time. You draw into a surface such as `<canvas data-gpu="NAME">`. Show the error when there is no GPU:

```roc
match GpuDevice.open!(io) {
	Ok(device) => # make buffers and kernels
	Err(Canceled) => return Err(Canceled)
	Err(e) => io.write!(|m| { ..m, status: GpuDevice.message(e) })
}
```

The examples `examples/gpu_l3` and `examples/mandelbrot` show a full kernel and a surface.

## Where it runs

| Host | GPU | Jobs and services |
|---|---|---|
| Web | In a browser with WebGPU | Yes |
| Blitz | Yes | Yes |
| macOS | With `libboink_gpu.dylib`, which `boink build` adds | Yes |
| Android | With the GPU library, in an app that calls `open!` | Yes |
| iOS | No (`Unsupported`) | Yes |
| DVUI | In a window app built by `boink build` or `boink dev` (not plain `roc build`), with wgpu-native beside it | Yes |

Without a GPU, a call gives `Unsupported(why)` or `NoGpu`. A job needs no GPU, so a pure Roc function can compute the same result there.

A web app with its own Content-Security-Policy needs `worker-src blob:`. On Blitz the memory of a job that was stopped or crashed stays until the app ends. On the other native hosts each job has a heap of its own, which goes back at once. A DVUI window app that draws with the GPU does not open on a computer with no GPU adapter.
