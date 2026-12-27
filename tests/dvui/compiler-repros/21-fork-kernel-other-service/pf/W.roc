## Services whose steps may fork to kernels (a reduced copy of roc-boink's core `Worker`).
## A service's step gives an answer or a `Fork`: the host runs kernel `kernel` on each chunk
## (a lane made by the kernel's `setup`, then `Lane.run` for each chunk), then calls the join.
## `kernel` hides the type `c` of a lane context in the closure `setup` returns.
W :: [].{

	Run :: { next : List(U8) -> W.Step }

	Service : { name : Str, start : List(U8) -> Try(W.Run, Str), kernels : List(W.Kernel) }

	Kernel : { name : Str, setup : List(U8) -> W.Lane }

	Lane :: { run : List(U8), List(U8) -> (W.Lane, List(U8)) }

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
				join : st, W.Joined -> W.Turn(st),
			},
		),
	]

	Joined : { results : List(List(U8)), shared : List(U8) }

	Step : [Answer(W.Run, List(U8)), Split(W.Split)]

	Split : { kernel : U32, stamp : U64, consts : List(U8), shared : List(U8), chunks : List(List(U8)), join : W.Join }

	Join :: { go : List(List(U8)), List(U8) -> W.Step }

	HostTurn : {
		run : Try(Box(W.Run), {}),
		join : Try(Box(W.Join), {}),
		answer : List(U8),
		service : U32,
		kernel : U32,
		stamp : U64,
		consts : List(U8),
		shared : List(U8),
		chunks : List(List(U8)),
	}

	forking : Str, (List(U8) -> Try(st, Str)), (st, List(U8) -> W.Turn(st)), List(W.Kernel) -> W.Service
	forking = |name, start, on, kernels| {
		name,
		start: |bytes|
			match start(bytes) {
				Ok(st) => Ok(run_of(st, on, kernels))
				Err(why) => Err(why)
			},
		kernels,
	}

	## The kernel's `setup` closure: one specialization of this lambda for each context type `c`.
	kernel : Str, (List(U8) -> c), (c, List(U8), List(U8) -> (c, List(U8))) -> W.Kernel
	kernel = |name, setup, run| { name, setup: |consts| lane_of(setup(consts), run) }

	serve : List(W.Service), Try(Box(W.Run), {}), List(U8) -> W.HostTurn
	serve = |services, run, msg|
		match run {
			Ok(b) => {
				r = Box.unbox(b)
				host_turn((r.next)(msg), 0)
			}
			Err({}) =>
				match start_at(services, msg) {
					Ok((i, r)) => { ..no_turn(Ok(Box.box(r)), Err({}), []), service: i }
					Err(why) => no_turn(Err({}), Err({}), why.to_utf8())
				}
		}

	fork_join : Box(W.Join), List(List(U8)), List(U8) -> W.HostTurn
	fork_join = |b, results, shared| {
		j = Box.unbox(b)
		host_turn((j.go)(results, shared), 0)
	}

	kernel_step : List(W.Service), U32, U32, Try(Box(W.Lane), {}), List(U8), List(U8) -> (Try(Box(W.Lane), {}), List(U8))
	kernel_step = |services, si, ki, lane, bytes, chunk|
		match lane {
			Ok(b) => {
				l = Box.unbox(b)
				(l2, out) = (l.run)(bytes, chunk)
				(Ok(Box.box(l2)), out)
			}
			Err({}) =>
				match services.get(si.to_u64()) {
					Ok(s) =>
						match s.kernels.get(ki.to_u64()) {
							Ok(k) => (Ok(Box.box((k.setup)(bytes))), [])
							Err(_) => crash "no kernel ${ki.to_str()} in service ${s.name}"
						}
					Err(_) => crash "no service ${si.to_str()}"
				}
		}
}

start_at : List(W.Service), List(U8) -> Try((U32, W.Run), Str)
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

no_turn : Try(Box(W.Run), {}), Try(Box(W.Join), {}), List(U8) -> W.HostTurn
no_turn = |run, join, answer| { run, join, answer, service: 0, kernel: 0, stamp: 0, consts: [], shared: [], chunks: [] }

host_turn : W.Step, U32 -> W.HostTurn
host_turn = |step, service|
	match step {
		Answer(r, out) => { ..no_turn(Ok(Box.box(r)), Err({}), out), service }
		Split(f) => {
			run: Err({}),
			join: Ok(Box.box(f.join)),
			answer: [],
			service,
			kernel: f.kernel,
			stamp: f.stamp,
			consts: f.consts,
			shared: f.shared,
			chunks: f.chunks,
		}
	}

lane_of : c, (c, List(U8), List(U8) -> (c, List(U8))) -> W.Lane
lane_of = |c, run| {
	run: |shared, chunk| {
		(c2, out) = run(c, shared, chunk)
		(lane_of(c2, run), out)
	},
}

step_of : W.Turn(st), (st, List(U8) -> W.Turn(st)), List(W.Kernel) -> W.Step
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
				join: { go: |results, shared| step_of(join(state, { results, shared }), on, kernels) },
			})
		}
	}

index_of : List(W.Kernel), Str -> U32
index_of = |kernels, name| {
	i = first_named(kernels.map(|k| k.name), name)
	if (i < kernels.len()) i.to_u32_wrap() else crash "no kernel ${name}"
}

run_of : st, (st, List(U8) -> W.Turn(st)), List(W.Kernel) -> W.Run
run_of = |st, on, kernels| { next: |msg| step_of(on(st, msg), on, kernels) }

