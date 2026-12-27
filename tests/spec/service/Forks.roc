import core.Worker

## A service whose steps fork (docs/design/perf/worker-fork-join.md), for app.roc and
## Services.roc: tests/spec/specs/service.scm on every host. A message of bytes forks one chunk a
## byte on the kernel `double` (2 b + the length of the constant bytes + the length of the shared
## bytes), then the results again on the kernel `inc` (b + 1), and answers the bytes as text. An
## empty message forks no chunks and answers "zero". `double` crashes on the byte 7.
Forks := [].{

	forker : Worker.Service
	forker = Worker.forking("forker", |_| Ok(0), step, kernels)

	## Another forking service with a state of another type, listed before `forker` in `main`, so
	## that a mix-up of their steps shows (`forker` must not run its step).
	other : Worker.Service
	other = Worker.forking("other", |_| Ok("x"), |s, msg| Fork({ kernel: "inc", stamp: 0, consts: [], shared: [], chunks: [msg], state: s, join: |t, _| Done(t, "other".to_utf8()) }), kernels)

	## The messages of the spec; the last but one crashes the service.
	messages : List(List(U8))
	messages = [[1, 2, 3], [], [4], [7], [1]]

	## "same" when `answers` start with the answers of the same messages in Roc with no host
	## (`Worker.run_turn`, the sequential path), else "differ".
	same : List(Str) -> Str
	same = |answers| {
		var $st = 0
		var $want = []
		for msg in messages.take_first(3) {
			match Worker.run_turn(kernels, step($st, msg)) {
				Ok((st2, out)) => {
					$st = st2
					$want = $want.append(Str.from_utf8(out) ?? "?")
				}
				Err(why) => {
					$want = $want.append(why)
				}
			}
		}
		if (answers.take_first(3) == $want) "same" else "differ"
	}
}

kernels : List(Worker.Kernel)
kernels = [
	Worker.kernel("double", |consts| consts.len().to_u8_wrap(), |c, shared, chunk| (c, chunk.map(|b| if (b == 7) crash "boom in a chunk" else b * 2 + c + shared.len().to_u8_wrap()))),
	Worker.kernel("inc", |_| {}, |c, _, chunk| (c, chunk.map(|b| b + 1))),
]

step : U64, List(U8) -> Worker.Turn(U64)
step = |n, msg|
	if msg.is_empty() {
		Fork({ kernel: "double", stamp: 1, consts: [0, 0], shared: [5], chunks: [], state: n, join: |k, j| Done(k, if (j.results.is_empty()) "zero".to_utf8() else []) })
	} else {
		Fork({
			kernel: "double",
			stamp: 1,
			consts: [0, 0],
			shared: [5],
			chunks: msg.map(|b| [b]),
			state: n,
			join: |k, j| Fork({ kernel: "inc", stamp: 1, consts: [], shared: j.shared, chunks: j.results, state: k, join: |k2, j2| Done(k2 + j2.results.len(), Str.join_with(j2.results.map(|r| (r.first() ?? 0).to_str()), " ").to_utf8()) }),
		})
	}
