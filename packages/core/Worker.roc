import Io
import Codec

## Roc jobs off the UI thread (docs/design/gpu-worker-design.md 7.1): a job is a pure
## function with a name, bytes in and bytes out, over `Io.op!` kinds 140 to 142. The host
## runs it away from the UI thread: the web host on a dedicated worker with its own wasm
## instance, the macOS, iOS, Android and DVUI hosts on a thread of their pool. A host with no pool
## answers `Unsupported`.
##
## The app lists its jobs in `main`, so a worker finds them by name:
##
## ```roc
## total : Worker.Job(List(U64), U64)
## total = Worker.job("total", Codec.msgpack({}), Codec.msgpack({}), |ns| ns.fold(0, |a, b| a + b))
##
## main = App.{ init!, view, jobs: [Worker.entry(total)] }
## ```
##
## and a task asks for it with `Worker.ask!(io, {}, total, numbers)`.
##
## A job sees only its input: it never sees the model, and it calls no effect. When the task
## that asked for it is canceled or ends, its jobs are canceled with it. `on_cancel: Stop`
## (the default) stops a running job; `Finish` lets it run to its end and drops the answer.
## A job past its `timeout_ms` (from the request) is stopped and answered `Timeout`. A job
## that crashes is answered `Lost` with the message, and the other jobs go on.
##
## A service is a job that lives: it keeps a state between messages, on its own thread, and
## is pure. The app lists it in `main.services`; a task opens it with `Worker.open!` and closes
## it with `Worker.close!` (kinds 150 and 151). `Worker.call!` sends a message and waits for its
## answer (kind 152). The service steps one message at a time, in order, and gives one answer
## for each message:
##
## ```roc
## counter : Worker.Service
## counter = Worker.service("counter", |_bytes| Ok(0.U64), |n, msg| (n + msg.len(), [msg.len().to_u8_wrap()]))
##
## main = App.{ init!, view, services: [counter] }
## ```
##
## The state is held in the `Run` closure, so the state type stays hidden and a step updates
## a unique state in place. A step makes no allocation of its own at --opt=speed and size: the
## next closure takes the block of the last one (a dev build makes one block per step).
## A service is not part of the task that opened it: it lives until `close!` or the end of the
## app. A service that crashes is lost; its port then refuses messages.
##
## A service step can use all cores of the host pool (docs/design/perf/worker-fork-join.md): it
## gives a `Fork` in place of `Done`. A fork is a list of chunks, the name of a kernel and a join.
## The host runs the kernel on each chunk on its pool, then calls the join with the results in
## chunk order. A join can fork again, so a step can have many phases. The step splits by the
## state and the message only, never by the core count: then the bits are the same on every host
## and for any number of lanes.
##
## ```roc
## squares : Worker.Kernel
## squares = Worker.kernel("squares", |_consts| {}, |ctx, _shared, chunk| (ctx, sum_of_squares(chunk)))
##
## step : U64, List(U8) -> Worker.Turn(U64)
## step = |total, msg| Fork({ kernel: "squares", stamp: 0, consts: [], shared: [], chunks: split(msg, 4096), state: total,
##     join: |t, { results, shared: _ }| { s = results.fold(0, |a, r| a + read_u64(r)); Done(t + s, write_u64(s)) } })
##
## summer : Worker.Service
## summer = Worker.forking("summer", |_| Ok(0), step, [squares])
## ```
##
## `run_turn` runs a turn in Roc with no host: the sequential path, the same split, kernel and join.
##
## A stream is a service that gives items one ask at a time, with progress (`unfold`); `stream!`
## reads it to its end. `fold_file!` gives a picked file to a service in pieces.
##
## ```roc
## lines : Worker.Unfold(Str, U64)
## lines = Worker.unfold("lines", Codec.msgpack({}), Codec.msgpack({}), |text| text.split_on("\n"), |rest|
##     match rest {
##         [] => End
##         [first, .. as more] => Item(first.count_utf8_bytes(), more)
##     })
##
## main = App.{ init!, view, services: [Worker.stream_service(lines)] }
## ```
Worker :: [].{

	## A job as `main` lists it. `run` is pure.
	Entry : { name : Str, run : List(U8) -> Try(List(U8), Str) }

	## A typed job: a name, two codecs and the function.
	Job(i, a) :: { name : Str, input : Codec(i), output : Codec(a), entry : Worker.Entry }

	## A job that was asked for: wait for it with `await!`.
	Pending(a) :: { id : U64, output : Codec(a) }

	## `timeout_ms` 0 or left out: none. `memory_mib` limits the memory of a job or a service in
	## MiB (0 or left out: none): past it the job or the service is lost with `Lost("memory
	## limit")`. Only the hosts with a heap for each job (macOS, iOS, Android, DVUI) read it. On
	## the web and Blitz it has no effect.
	## `on_quit: Finish` makes a quit of a macOS app wait for the job, or for the service while it
	## is open (`Stop`, the default, does not). The other hosts do not read it.
	Spec : { timeout_ms ?: U64, on_cancel ?: [Stop, Finish], memory_mib ?: U64, on_quit ?: [Stop, Finish] }

	## A service as the host holds it: one step gives an answer and the next `Run`, or a fork.
	Run :: { next : Box(Worker.Next) }

	## The function of a `Run`: one step. It is boxed (an erased function) and the host holds that
	## box (`HostTurn.run`): the box is the function's own allocation, which the next step reuses.
	## A box of the record `Run` was one more allocation for each step.
	Next : List(U8) -> Worker.Step

	## A service as `main.services` lists it, by name. `start` and the steps are pure. `kernels`
	## are the kernels its steps may fork to (`Worker.service` gives none).
	Service : { name : Str, start : List(U8) -> Try(Worker.Run, Str), kernels : List(Worker.Kernel) }

	## Pure work for forks. A lane calls `setup` once for each new stamp of the constant bytes,
	## then the `run` of the `Lane` for each chunk it takes. `setup` is boxed (an erased
	## function): with it unboxed, the pinned Roc (nightly-2026-12-16, `--specialize=yes`) ran
	## the setup of a kernel of another service when `main.services` had two forking services
	## (docs/gpu/roc-compiler-bugs.md, bug 21).
	Kernel : { name : Str, setup : Box(List(U8) -> Worker.Lane) }

	## The context of a lane, its type hidden in the closure (as `Run` hides a service state).
	## `run` gets the shared bytes of the fork and one chunk, and gives the next context (so its
	## scratch lists are reused) and the result of the chunk.
	Lane :: { run : Box(Worker.ChunkRun) }

	## The function of a `Lane`: one chunk. The host holds it boxed, as `Next`.
	ChunkRun : List(U8), List(U8) -> (Worker.Lane, List(U8))

	## What one service step gives: the next state and an answer, or a fork. A fork: the host
	## runs the kernel `kernel` on each chunk, then calls `join` with the state and the results
	## in chunk order. `consts` are bytes that change rarely (a lane runs `setup` on them again
	## only for a new `stamp`); `shared` are bytes for every chunk of this fork, read only.
	## `chunks` may be empty: then the join runs at once, and no lane is made. Nominal, because
	## the join gives a `Turn` again; a package that does not import `core` gives a turn of its
	## own shape, and the app maps it to this one.
	Turn(st) := [
		Done(st, List(U8)),
		Fork(
			{
				kernel : Str,
				stamp : U64,
				consts : List(U8),
				shared : List(U8),
				chunks : List(List(U8)),
				state : st,
				join : st, Worker.Joined -> Worker.Turn(st),
			},
		),
	]

	## The results in chunk order, and the shared bytes back for reuse.
	Joined : { results : List(List(U8)), shared : List(U8) }

	## A step as the host sees it (types erased): an answer, or a fork with the kernel as its
	## index in the service's `kernels`.
	Step : [Answer(Worker.Run, List(U8)), Split(Worker.Split)]

	## A fork as the host sees it.
	Split : { kernel : U32, stamp : U64, consts : List(U8), shared : List(U8), chunks : List(List(U8)), join : Worker.Join }

	## The rest of a turn after a fork: the results in chunk order and the shared bytes in.
	Join :: { go : Box(Worker.Resume) }

	## The function of a `Join`. The host holds it boxed, as `Next`.
	Resume : List(List(U8)), List(U8) -> Worker.Step

	## For platforms (`roc_service`, `roc_fork_join`): one turn of a service. With `run` the service
	## steps on (an answer, `answer`); with `join` it waits for the fork in `kernel`, `stamp`,
	## `consts`, `shared` and `chunks`; with neither its start failed and `answer` is why.
	## `service` is the index of the service in `main.services` (set by a start).
	HostTurn : {
		run : Try(Box(Worker.Next), {}),
		join : Try(Box(Worker.Resume), {}),
		answer : List(U8),
		service : U32,
		kernel : U32,
		stamp : U64,
		consts : List(U8),
		shared : List(U8),
		chunks : List(List(U8)),
	}

	## A typed stream: its service and the codecs of its input and items (`unfold`).
	Unfold(i, a) :: { service : Worker.Service, input : Codec(i), output : Codec(a) }

	## How much of a stream's work is done, in the unit the step chooses.
	Progress : { done : U64, total : U64 }

	## What one step of a stream gives: an item, several items at once, or progress, each with the
	## next state; or the end.
	Yield(st, a) : [Item(a, st), Items(List(a), st), Progress(Worker.Progress, st), End]

	## What `stream!` hands to its callback.
	Event(a) : [Item(a), Progress(Worker.Progress)]

	## Why `fold_file!` has no result: an `Error` of the service, or why the file was not read
	## (`Io.read_file_range!`).
	FoldError : [Unsupported(Str), Timeout, Lost(Str), Refused, Encode(Str), Decode(Str), Canceled, Gone, Unreadable(Str), TooLarge(U64)]

	## An open service: what `call!` and `close!` take.
	Port :: { id : U32 }

	## Why a job has no answer: `Canceled` when the job or the asking task was canceled.
	Error : [Unsupported(Str), Timeout, Lost(Str), Refused, Encode(Str), Decode(Str), Canceled]

	## The job `name`: `f` between the two codecs.
	job : Str, Codec(i), Codec(a), (i -> a) -> Worker.Job(i, a)
	job = |name, input, output, f| {
		run = |bytes|
			match Codec.decode(input, bytes) {
				Ok(v) => Codec.encode(output, f(v)).map_err(|Unencodable(why)| "encode: ${why}")
				Err(Invalid(why)) => Err("decode: ${why}")
			}
		{ name, input, output, entry: { name, run } }
	}

	## What `main.jobs` lists for this job.
	entry : Worker.Job(i, a) -> Worker.Entry
	entry = |j| j.entry

	## Ask for a job and go on: wait for it later with `await!`.
	submit! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(Worker.Pending(a), Worker.Error)
	submit! = |io, spec, j, input| {
		bytes = Codec.encode(j.input, input) ? |Unencodable(why)| Encode(why)
		a = io.op!(140, 0, spec_text(j.name, spec), bytes)
		if (a.status == 200) Ok({ id: a.num, output: j.output }) else Err(error_of(a))
	}

	## Wait for a job's answer. A cancellation point: `Err(Canceled)` when this task is
	## canceled (the job is canceled too).
	await! : Io(s), Worker.Pending(a) => Try(a, Worker.Error)
	await! = |io, p| {
		a = io.op!(141, p.id, "", [])
		if a.status == 200 {
			Codec.decode(p.output, a.body).map_err(|Invalid(why)| Decode(why))
		} else {
			Err(error_of(a))
		}
	}

	## Ask for a job and wait for its answer. A cancellation point.
	ask! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(a, Worker.Error)
	ask! = |io, spec, j, input| {
		p = Worker.submit!(io, spec, j, input)?
		Worker.await!(io, p)
	}

	## Cancel a job: a later `await!` gives `Err(Canceled)`.
	cancel! : Io(s), Worker.Pending(a) => {}
	cancel! = |io, p| {
		_ = io.op!(142, p.id, "", [])
		{}
	}

	## The service `name`: the first function makes the first state from the start bytes, the
	## second gives the next state and the answer of one message.
	service : Str, (List(U8) -> Try(st, Str)), (st, List(U8) -> (st, List(U8))) -> Worker.Service
	service = |name, start, on| {
		name,
		start: |bytes|
			match start(bytes) {
				Ok(st) => Ok(plain_of(st, on))
				Err(why) => Err(why)
			},
		kernels: [],
	}

	## A service whose steps may fork to `kernels`: as `service`, but a step gives a `Turn`.
	forking : Str, (List(U8) -> Try(st, Str)), (st, List(U8) -> Worker.Turn(st)), List(Worker.Kernel) -> Worker.Service
	forking = |name, start, on, kernels| {
		name,
		start: |bytes|
			match start(bytes) {
				Ok(st) => Ok(run_of(st, on, kernels))
				Err(why) => Err(why)
			},
		kernels,
	}

	## A kernel: `setup` makes the lane context from the constant bytes, `run` does one chunk with
	## the context, the shared bytes and the chunk. Both are pure. A result must not depend on
	## the chunks a lane ran before: a context holds only constants and scratch.
	kernel : Str, (List(U8) -> c), (c, List(U8), List(U8) -> (c, List(U8))) -> Worker.Kernel
	kernel = |name, setup, run| { name, setup: Box.box(|consts| lane_of(setup(consts), run)) }

	## Run a turn to its end in Roc, with no host: each fork in order, each chunk on one lane
	## made by `setup`, the join with the results in chunk order. `Err` names a kernel that
	## `kernels` lacks.
	run_turn : List(Worker.Kernel), Worker.Turn(st) -> Try((st, List(U8)), Str)
	run_turn = |kernels, turn|
		match turn {
			Done(st, out) => Ok((st, out))
			Fork(f) =>
				match kernels.find_first(|k| k.name == f.kernel) {
					Ok(k) => {
						join = f.join
						shared = f.shared
						results = run_chunks(Box.unbox(k.setup), f.consts, shared, f.chunks)
						Worker.run_turn(kernels, join(f.state, { results, shared }))
					}
					Err(_) => Err("no kernel ${f.kernel}")
				}
		}

	## Start the service `s` on its own thread with the start bytes `bytes`. `Err(Lost(why))`
	## when its start fails or crashes; `Err(Unsupported(why))` on a host with no services.
	open! : Io(t), Worker.Service, List(U8) => Try(Worker.Port, Worker.Error)
	open! = |io, s, bytes| Worker.open_with!(io, {}, s, bytes)

	## `open!` with a spec: its `memory_mib` limits the service's memory, and `on_quit: Finish`
	## makes a quit wait while the service is open. `timeout_ms` and `on_cancel` have no effect
	## on a service.
	open_with! : Io(t), Worker.Spec, Worker.Service, List(U8) => Try(Worker.Port, Worker.Error)
	open_with! = |io, spec, s, bytes| {
		a = io.op!(150, 0, spec_text(s.name, spec), bytes)
		if (a.status == 200) Ok({ id: a.num.to_u32_wrap() }) else Err(error_of(a))
	}

	## Send one message to a service and wait for its answer. A cancellation point:
	## `Err(Canceled)` when this task is canceled; the service steps the message all the same.
	## `Err(Refused)` when the port is closed or its service was lost, `Err(Lost(why))` when the
	## service crashes on this message.
	call! : Io(t), Worker.Port, List(U8) => Try(List(U8), Worker.Error)
	call! = |io, p, bytes| {
		a = io.op!(152, p.id.to_u64(), "", bytes)
		if (a.status == 200) Ok(a.body) else Err(error_of(a))
	}

	## The stream `name`: `init` makes the first state from the input, `step` gives the next item,
	## items or progress from a state, until `End`. List it in `main.services` with `stream_service`.
	unfold : Str, Codec(i), Codec(a), (i -> st), (st -> Worker.Yield(st, a)) -> Worker.Unfold(i, a)
	unfold = |name, input, output, init, step| {
		streaming = Worker.service(
			name,
			|bytes|
				match Codec.decode(input, bytes) {
					Ok(v) => Ok(Running(init(v)))
					Err(Invalid(why)) => Err("decode: ${why}")
				},
			|state, _ask| stream_step(output, step, state),
		)
		{ service: streaming, input, output }
	}

	## What `main.services` lists for this stream.
	stream_service : Worker.Unfold(i, a) -> Worker.Service
	stream_service = |s| s.service

	## Open the stream `s` with `input`, hand each item and progress to `on_item!` until the end,
	## and close it: also when this task is canceled or `on_item!` gives `Err(Canceled)`.
	## `timeout_ms` of `spec` limits the whole stream; the time is checked between two answers,
	## so it does not stop a step that never ends. `on_cancel` has no effect on a stream.
	stream! : Io(s), Worker.Spec, Worker.Unfold(i, a), i, (Worker.Event(a), Io(s) => Try({}, [Canceled])) => Try({}, Worker.Error)
	stream! = |io, spec, s, input, on_item!| {
		bytes = Codec.encode(s.input, input) ? |Unencodable(why)| Encode(why)
		deadline = deadline_of!(io, spec)
		port = Worker.open_with!(io, spec, s.service, bytes)?
		result = read_stream!(io, deadline, port, s.output, on_item!)
		Worker.close!(io, port)
		result
	}

	## Give the picked file `file` to the service `s`: open it with `start`, send the file in
	## pieces of 1 MiB at most, one message each, then an empty message, and give the answer to
	## that one. The answers to the pieces are dropped. The service is closed at the end, also
	## when this task is canceled. `timeout_ms` is as in `stream!`.
	fold_file! : Io(s), Worker.Spec, Worker.Service, U32, List(U8) => Try(List(U8), Worker.FoldError)
	fold_file! = |io, spec, s, file, start| {
		deadline = deadline_of!(io, spec)
		port =
			match Worker.open_with!(io, spec, s, start) {
				Ok(p) => p
				Err(e) => return Err(fold_error(e))
			}
		result = send_file!(io, deadline, port, file)
		Worker.close!(io, port)
		result
	}

	## Stop a service. Its messages that are not stepped yet are dropped; later ones are refused.
	close! : Io(t), Worker.Port => {}
	close! = |io, p| {
		_ = io.op!(151, p.id.to_u64(), "", [])
		{}
	}

	## The number of a port, for command lists and mail records.
	port_id : Worker.Port -> U32
	port_id = |p| p.id

	## Why a job has no answer, for people.
	message : Worker.Error -> Str
	message = |e|
		match e {
			Unsupported(why) => "unsupported: ${why}"
			Timeout => "timed out"
			Lost(why) => "lost: ${why}"
			Refused => "refused"
			Encode(why) => "input not encodable: ${why}"
			Decode(why) => "answer not readable: ${why}"
			Canceled => "canceled"
		}

	## For platforms (`roc_job`): the message is the job's name, a 0 byte and the input. The
	## answer is 1 and the output, or 0 and the error text.
	run_message : List(Worker.Entry), List(U8) -> List(U8)
	run_message = |entries, msg| {
		var $at = 0
		while $at < msg.len() and msg.get($at) != Ok(0) {
			$at = $at + 1
		}
		name = Str.from_utf8(msg.take_first($at)) ?? ""
		out =
			match entries.find_first(|e| e.name == name) {
				Ok(e) => (e.run)(msg.drop_first($at + 1))
				Err(_) => Err("no job ${name}")
			}
		match out {
			Ok(bytes) => [1].concat(bytes)
			Err(why) => [0].concat(why.to_utf8())
		}
	}

	## For platforms (`roc_service`, with no `Run`): the message is the service's name, a 0 byte and the
	## start bytes.
	start_message : List(Worker.Service), List(U8) -> Try(Worker.Run, Str)
	start_message = |services, msg|
		match start_at(services, msg) {
			Ok((_, run)) => Ok(run)
			Err(why) => Err(why)
		}

	## For platforms (`roc_service`): with no `Run` a start (see `start_message`), with a `Run` one
	## step, which consumes the box (the state is updated in place).
	serve : List(Worker.Service), Try(Box(Worker.Next), {}), List(U8) -> Worker.HostTurn
	serve = |services, run, msg|
		match run {
			Ok(b) => {
				next = Box.unbox(b)
				host_turn(next(msg), 0)
			}
			Err({}) =>
				match start_at(services, msg) {
					Ok((i, r)) => { ..no_turn(Ok(r.next), Err({}), []), service: i }
					Err(why) => no_turn(Err({}), Err({}), why.to_utf8())
				}
		}

	## For platforms (`roc_fork_join`): the results of a fork in chunk order and its shared bytes
	## back; the next turn. Consumes the box.
	fork_join : Box(Worker.Resume), List(List(U8)), List(U8) -> Worker.HostTurn
	fork_join = |b, results, shared| {
		go = Box.unbox(b)
		host_turn(go(results, shared), 0)
	}

	## For platforms (`roc_kernel`): kernel `kernel` of service `service` (indexes in
	## `main.services` and its `kernels`). With no `Lane` it runs `setup` on `bytes` (the constant
	## bytes) and gives the lane and no result; with a `Lane` it runs the chunk `chunk` with the
	## shared bytes `bytes`, which consumes the box. A crash when the kernel does not exist.
	kernel_step : List(Worker.Service), U32, U32, Try(Box(Worker.ChunkRun), {}), List(U8), List(U8) -> (Try(Box(Worker.ChunkRun), {}), List(U8))
	kernel_step = |services, si, ki, lane, bytes, chunk|
		match lane {
			Ok(b) => {
				run = Box.unbox(b)
				(l2, out) = run(bytes, chunk)
				(Ok(l2.run), out)
			}
			Err({}) =>
				match services.get(si.to_u64()) {
					Ok(s) =>
						match s.kernels.get(ki.to_u64()) {
							Ok(k) => {
								l = (Box.unbox(k.setup))(bytes)
								(Ok(l.run), [])
							}
							Err(_) => crash "no kernel ${ki.to_str()} in service ${s.name}"
						}
					Err(_) => crash "no service ${si.to_str()}"
				}
		}

	## For platforms with no services in `main`: the turn that keeps `run` and `join` as they are.
	idle_turn : Try(Box(Worker.Next), {}), Try(Box(Worker.Resume), {}) -> Worker.HostTurn
	idle_turn = |run, join| no_turn(run, join, [])
}

# The most file bytes in one message of `fold_file!`.
fold_piece_bytes : U64
fold_piece_bytes = 1_048_576

# The time on `io`'s clock after which a stream or a fold gives `Timeout`, or `None`.
deadline_of! : Io(s), Worker.Spec => [None, At(I64)]
deadline_of! = |io, spec| {
	timeout = spec.?timeout_ms ?? 0
	if (timeout == 0) None else At(io.now!() + timeout.to_i64_wrap())
}

past! : Io(s), [None, At(I64)] => Bool
past! = |io, deadline|
	match deadline {
		At(end) => io.now!() >= end
		None => Bool.False
	}

read_stream! : Io(s), [None, At(I64)], Worker.Port, Codec(a), (Worker.Event(a), Io(s) => Try({}, [Canceled])) => Try({}, Worker.Error)
read_stream! = |io, deadline, port, output, on_item!| {
	var $ended = Bool.False
	while !$ended {
		if past!(io, deadline) {
			return Err(Timeout)
		}
		reply = Worker.call!(io, port, [])?
		match read_reply(output, reply)? {
			Items(items) =>
				for item in items {
					on_item!(Item(item), io)?
				}
			Progress(p) => on_item!(Progress(p), io)?
			End => {
				$ended = Bool.True
			}
		}
	}
	Ok({})
}

send_file! : Io(s), [None, At(I64)], Worker.Port, U32 => Try(List(U8), Worker.FoldError)
send_file! = |io, deadline, port, file| {
	var $at = 0.U64
	var $more = Bool.True
	while $more {
		if past!(io, deadline) {
			return Err(Timeout)
		}
		piece =
			match io.read_file_range!(file, $at, fold_piece_bytes) {
				Ok(bytes) => bytes
				Err(Canceled) => return Err(Canceled)
				Err(Gone) => return Err(Gone)
				Err(Unreadable(why)) => return Err(Unreadable(why))
				Err(TooLarge(size)) => return Err(TooLarge(size))
			}
		$at = $at + piece.len()
		$more = piece.len() == fold_piece_bytes
		if !piece.is_empty() {
			match Worker.call!(io, port, piece) {
				Ok(_) => {}
				Err(e) => return Err(fold_error(e))
			}
		}
	}
	Worker.call!(io, port, []).map_err(fold_error)
}

fold_error : Worker.Error -> Worker.FoldError
fold_error = |e|
	match e {
		Unsupported(why) => Unsupported(why)
		Timeout => Timeout
		Lost(why) => Lost(why)
		Refused => Refused
		Encode(why) => Encode(why)
		Decode(why) => Decode(why)
		Canceled => Canceled
	}

# The state of a stream's service: `Ended` once the step gave `End`, so it is not asked again.
# The step consumes the state, so it stays unique.
stream_step : Codec(a), (st -> Worker.Yield(st, a)), [Running(st), Ended] -> ([Running(st), Ended], List(U8))
stream_step = |output, step, state|
	match state {
		Ended => (Ended, [reply_end])
		Running(st) =>
			match step(st) {
				Item(item, next) => (Running(next), items_reply(output, [item]))
				Items(items, next) => (Running(next), items_reply(output, items))
				Progress(p, next) => (Running(next), [reply_progress].concat(le_u64(p.done)).concat(le_u64(p.total)))
				End => (Ended, [reply_end])
			}
	}

# The first byte of a stream's answer.
reply_end : U8
reply_end = 0

# Then each item: its length (u32 little endian) and its bytes.
reply_items : U8
reply_items = 1

# Then `done` and `total` (u64 little endian).
reply_progress : U8
reply_progress = 2

# Then why an item could not be encoded.
reply_unencodable : U8
reply_unencodable = 3

items_reply : Codec(a), List(a) -> List(U8)
items_reply = |output, items| {
	var $out = [reply_items]
	for item in items {
		match Codec.encode(output, item) {
			Ok(bytes) => {
				$out = (bytes.len().append_le_bytes_to($out, 4) ?? $out).concat(bytes)
			}
			Err(Unencodable(why)) => return [reply_unencodable].concat(why.to_utf8())
		}
	}
	$out
}

le_u64 : U64 -> List(U8)
le_u64 = |n| n.append_le_bytes_to([], 8) ?? []

# One answer of a stream's service, read.
read_reply : Codec(a), List(U8) -> Try([Items(List(a)), Progress(Worker.Progress), End], Worker.Error)
read_reply = |output, reply|
	match reply.first() {
		Ok(0) => Ok(End)
		Ok(1) => {
			var $items = []
			var $at = 1
			while $at < reply.len() {
				len = (U32.from_le_bytes(reply, $at) ?? 0).to_u64()
				match Codec.decode(output, reply.sublist({ start: $at + 4, len })) {
					Ok(item) => {
						$items = $items.append(item)
					}
					Err(Invalid(why)) => return Err(Decode(why))
				}
				$at = $at + 4 + len
			}
			Ok(Items($items))
		}
		Ok(2) => Ok(Progress({ done: U64.from_le_bytes(reply, 1) ?? 0, total: U64.from_le_bytes(reply, 9) ?? 0 }))
		Ok(3) => Err(Encode(Str.from_utf8(reply.drop_first(1)) ?? ""))
		_ => Err(Decode("not a stream answer"))
	}

# The service of `msg` (name, 0, start bytes) started, with its index in `services`.
start_at : List(Worker.Service), List(U8) -> Try((U32, Worker.Run), Str)
start_at = |services, msg| {
	var $at = 0
	while $at < msg.len() and msg.get($at) != Ok(0) {
		$at = $at + 1
	}
	name = Str.from_utf8(msg.take_first($at)) ?? ""
	i = first_named(services.map(|e| e.name), name)
	match services.get(i) {
		Ok(e) =>
			match (e.start)(msg.drop_first($at + 1)) {
				Ok(r) => Ok((i.to_u32_wrap(), r))
				Err(why) => Err(why)
			}
		Err(_) => Err("no service ${name}")
	}
}

# The index of the first `name` in `names`, or the length when there is none. A `for` loop:
# a `while` loop with a guarded match gave a wrong index at --opt=speed.
first_named : List(Str), Str -> U64
first_named = |names, name| {
	var $i = 0
	var $hit = names.len()
	for n in names {
		if $hit == names.len() and n == name {
			$hit = $i
		}
		$i = $i + 1
	}
	$hit
}

# A turn with no fork.
no_turn : Try(Box(Worker.Next), {}), Try(Box(Worker.Resume), {}), List(U8) -> Worker.HostTurn
no_turn = |run, join, answer| { run, join, answer, service: 0, kernel: 0, stamp: 0, consts: [], shared: [], chunks: [] }

# A step as the host takes it.
host_turn : Worker.Step, U32 -> Worker.HostTurn
host_turn = |step, service|
	match step {
		Answer(r, out) => { ..no_turn(Ok(r.next), Err({}), out), service }
		Split(f) => {
			run: Err({}),
			join: Ok(f.join.go),
			answer: [],
			service,
			kernel: f.kernel,
			stamp: f.stamp,
			consts: f.consts,
			shared: f.shared,
			chunks: f.chunks,
		}
	}

# Each chunk on one lane made by `setup` from `consts`, the results in chunk order. No lane when
# there are no chunks.
run_chunks : (List(U8) -> Worker.Lane), List(U8), List(U8), List(List(U8)) -> List(List(U8))
run_chunks = |setup, consts, shared, chunks|
	if chunks.is_empty() {
		[]
	} else {
		var $lane = setup(consts)
		var $out = List.with_capacity(chunks.len())
		for chunk in chunks {
			run = Box.unbox($lane.run)
			(l2, r) = run(shared, chunk)
			$lane = l2
			$out = $out.append(r)
		}
		$out
	}

# The `Lane` of a context: each chunk captures the next context, so it stays unique.
lane_of : c, (c, List(U8), List(U8) -> (c, List(U8))) -> Worker.Lane
lane_of = |c, run| {
	run: Box.box(
		|shared, chunk| {
			(c2, out) = run(c, shared, chunk)
			(lane_of(c2, run), out)
		},
	),
}

# A turn as a host step: a fork names its kernel by its index in `kernels`; a kernel that
# `kernels` lacks crashes the step (the service is lost, as in `run_turn`'s `Err`).
step_of : Worker.Turn(st), (st, List(U8) -> Worker.Turn(st)), List(Worker.Kernel) -> Worker.Step
step_of = |turn, on, kernels|
	match turn {
		Done(st, out) => Answer(run_of(st, on, kernels), out)
		Fork(f) => {
			k = index_of(kernels, f.kernel)
			join = f.join
			state = f.state
			Split({
				kernel: k,
				stamp: f.stamp,
				consts: f.consts,
				shared: f.shared,
				chunks: f.chunks,
				join: { go: Box.box(|results, shared| step_of(join(state, { results, shared }), on, kernels)) },
			})
		}
	}

index_of : List(Worker.Kernel), Str -> U32
index_of = |kernels, name| {
	i = first_named(kernels.map(|k| k.name), name)
	if (i < kernels.len()) i.to_u32_wrap() else crash "no kernel ${name}"
}

# The `Run` of a state of `Worker.service`: each step captures the next state, so the state
# stays unique. Not `run_of` with a step that wraps `on`: with that, a service of an app with
# many services ran the step of another one at --opt=speed (nightly 12-16).
plain_of : st, (st, List(U8) -> (st, List(U8))) -> Worker.Run
plain_of = |st, on| {
	next: Box.box(
		|msg| {
			(st2, out) = on(st, msg)
			Answer(plain_of(st2, on), out)
		},
	),
}

# The `Run` of a state: each step captures the next state, so the state stays unique.
run_of : st, (st, List(U8) -> Worker.Turn(st)), List(Worker.Kernel) -> Worker.Run
run_of = |st, on, kernels| { next: Box.box(|msg| step_of(on(st, msg), on, kernels)) }

# In the text of kind 140: `boink build` (zig/boink/src/site.zig `jobs_mark`) puts jobs.js in a
# web site only when the wasm holds it. Longer than 11 bytes, so that it is not a small string.
submit_mark : Str
submit_mark = "boink:core.Worker.submit!"

# The text of kinds 140 and 150: `NAME\tTIMEOUT_MS\tON_CANCEL\tMEMORY_MIB\tON_QUIT\tMARK`. The
# last field is the mark that `boink build` finds in the wasm: then the site gets jobs.js.
spec_text : Str, Worker.Spec -> Str
spec_text = |name, spec| {
	timeout = spec.?timeout_ms ?? 0
	cancel = match spec.?on_cancel {
		Ok(Finish) => "1"
		_ => "0"
	}
	memory = spec.?memory_mib ?? 0
	quit = match spec.?on_quit {
		Ok(Finish) => "1"
		_ => "0"
	}
	"${name}\t${timeout.to_str()}\t${cancel}\t${memory.to_str()}\t${quit}\t${submit_mark}"
}

expect spec_text("sum", {}) == "sum\t0\t0\t0\t0\t${submit_mark}"

expect spec_text("sum", { timeout_ms: 50, on_cancel: Finish, memory_mib: 64, on_quit: Finish }) == "sum\t50\t1\t64\t1\t${submit_mark}"

# An answer as an error (the statuses of kinds 140 to 142, 150 and 152).
error_of : Io.Answer -> Worker.Error
error_of = |a|
	match a.status {
		2 => Canceled
		3 => Unsupported(a.text)
		7 => Timeout
		11 => Lost(a.text)
		12 => Refused
		n => Lost("status ${n.to_str()}: ${a.text}")
	}

expect error_of({ status: 7, num: 0, text: "", body: [] }) == Timeout

expect error_of({ status: 12, num: 0, text: "", body: [] }) == Refused

expect Worker.run_message([], "sum\u(0)".to_utf8()) == [0].concat("no job sum".to_utf8())

expect {
	double = Worker.job("double", Codec.text, Codec.text, |s| "${s}${s}")
	Worker.run_message([Worker.entry(double)], "double\u(0)ab".to_utf8()) == [1].concat("abab".to_utf8())
}

expect {
	counter = Worker.service("counter", |b| Ok(b.len()), |n, msg| (n + msg.len(), [(n + msg.len()).to_u8_wrap()]))
	t0 = Worker.serve([counter], Err({}), "counter\u(0)ab".to_utf8())
	t1 = Worker.serve([counter], t0.run, [9, 9, 9])
	t2 = Worker.serve([counter], t1.run, [9])
	t0.answer == [] and t1.answer == [5] and t2.answer == [6] and t2.join.is_err() and t2.run.is_ok()
}

expect {
	t = Worker.serve([], Err({}), "physics\u(0)".to_utf8())
	t.run.is_err() and t.join.is_err() and t.answer == "no service physics".to_utf8()
}

# The tests of the fork (docs/design/perf/worker-fork-join.md, F1). `doubles` doubles each byte
# of a chunk; its context counts nothing, so a used lane gives what a fresh one gives.
doubles : Worker.Kernel
doubles = Worker.kernel("doubles", |consts| consts.len(), |n, shared, chunk| (n, chunk.map(|b| b * 2 + n.to_u8_wrap() + shared.len().to_u8_wrap())))

# Its setup crashes: no fork with no chunks may make a lane. The context type is named
# (`no_lane_setup`): with a free type there, `roc test --specialize=yes` crashed in monotype
# (nightly-2026-12-16).
no_lane : Worker.Kernel
no_lane = Worker.kernel("no_lane", no_lane_setup, |c, _, chunk| (c, chunk))

no_lane_setup : List(U8) -> {}
no_lane_setup = |_| crash "a lane for no chunks"

# One phase: the message in chunks of 2 bytes, the results joined in chunk order. The state
# counts the steps.
halves : U64, List(U8) -> Worker.Turn(U64)
halves = |n, msg| Fork({ kernel: "doubles", stamp: 1, consts: [], shared: [], chunks: pairs(msg), state: n, join: |k, j| Done(k + 1, j.results.join()) })

pairs : List(U8) -> List(List(U8))
pairs = |msg| {
	var $out = []
	var $at = 0
	while $at < msg.len() {
		$out = $out.append(msg.sublist({ start: $at, len: 2 }))
		$at = $at + 2
	}
	$out
}

# Two phases: the second forks on the results of the first, with constant and shared bytes.
twice : U64, List(U8) -> Worker.Turn(U64)
twice = |n, msg|
	Fork({
		kernel: "doubles",
		stamp: 1,
		consts: [],
		shared: [],
		chunks: pairs(msg),
		state: n,
		join: |k, j| Fork({ kernel: "doubles", stamp: 2, consts: [0, 0, 0], shared: [0], chunks: j.results, state: k, join: |k2, j2| Done(k2 + 1, j2.results.join().concat(j2.shared)) }),
	})

expect Worker.run_turn([doubles], halves(0, [1, 2, 3, 4, 5])) == Ok((1, [2, 4, 6, 8, 10]))

expect Worker.run_turn([doubles], twice(0, [1, 2, 3])) == Ok((1, [8, 12, 16, 0]))

expect Worker.run_turn([no_lane], Fork({ kernel: "no_lane", stamp: 0, consts: [], shared: [], chunks: [], state: 3.U64, join: |k, j| Done(k, [j.results.len().to_u8_wrap()]) })) == Ok((3, [0]))

expect Worker.run_turn([doubles], Fork({ kernel: "triples", stamp: 0, consts: [], shared: [], chunks: [[1]], state: 0.U64, join: |k, _| Done(k, []) })) == Err("no kernel triples")

# The host path: each chunk on a lane of its own through `kernel_step`, then `fork_join`; the
# same answer as `run_turn`.
host_run : List(Worker.Service), U32, Worker.HostTurn -> (Worker.HostTurn, U64)
host_run = |services, si, t0| {
	var $t = t0
	var $forks = 0
	while $t.join.is_ok() {
		match $t.join {
			Ok(j) => {
				var $results = []
				for chunk in $t.chunks {
					(lane, _) = Worker.kernel_step(services, si, $t.kernel, Err({}), $t.consts, [])
					(_, r) = Worker.kernel_step(services, si, $t.kernel, lane, $t.shared, chunk)
					$results = $results.append(r)
				}
				$t = Worker.fork_join(j, $results, $t.shared)
				$forks = $forks + 1
			}
			Err(_) => {}
		}
	}
	($t, $forks)
}

expect {
	s = Worker.forking("twice", |_| Ok(0), twice, [no_lane, doubles])
	services = [Worker.service("other", |_| Ok({}), |u, m| (u, m)), s]
	t0 = Worker.serve(services, Err({}), "twice\u(0)".to_utf8())
	t1 = Worker.serve(services, t0.run, [1, 2, 3])
	(t2, forks) = host_run(services, t0.service, t1)
	t0.service == 1 and t1.kernel == 1 and t1.chunks == [[1, 2], [3]] and forks == 2 and t2.answer == [8, 12, 16, 0] and t2.run.is_ok()
}

expect
	match Worker.start_message([], "physics\u(0)".to_utf8()) {
		Ok(_) => Bool.False
		Err(why) => why == "no service physics"
	}

# A stream on `run_turn`: each ask is a message; the answers are read back as `stream!` reads them.
counting : Worker.Unfold(U64, U64)
counting = Worker.unfold(
	"counting",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| { n, next: 0 },
	|st|
		if st.next == st.n {
			End
		} else if st.next == 1 {
			Items([st.next, st.next + 10], { ..st, next: st.next + 1 })
		} else if st.next == 2 {
			Progress({ done: st.next, total: st.n }, { ..st, next: st.next + 1 })
		} else {
			Item(st.next, { ..st, next: st.next + 1 })
		},
)

# The answers to `asks` empty messages of the stream's service started with `input`.
answers : Worker.Service, List(U8), U64 -> List(List(U8))
answers = |s, input, asks| {
	var $turn = Worker.serve([s], Err({}), s.name.to_utf8().append(0).concat(input))
	var $out = []
	for _ in 0.U64..<asks {
		$turn = Worker.serve([s], $turn.run, [])
		$out = $out.append($turn.answer)
	}
	$out
}

expect {
	input = Codec.encode(counting.input, 4) ?? []
	read = answers(Worker.stream_service(counting), input, 6).map(|r| read_reply(counting.output, r))
	read == [Ok(Items([0])), Ok(Items([1, 11])), Ok(Progress({ done: 2, total: 4 })), Ok(Items([3])), Ok(End), Ok(End)]
}

expect {
	s = Worker.stream_service(counting)
	(s.start)([0xc1]).is_err()
}

expect read_reply(Codec.text, [9]) == Err(Decode("not a stream answer"))
