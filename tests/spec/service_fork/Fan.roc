import core.Codec
import core.Io
import core.View
import core.Worker

## The forking service and the app parts of tests/spec/specs/service_fork.scm and
## service_fork_one.scm (docs/design/perf/worker-fork-join.md 13: F4, F8, F9), in the core
## vocabulary only, for app.roc (web, Blitz), app_dvui.roc and app_macos.roc. Messages:
##
## | Message | Fork |
## | --- | --- |
## | `[seed, n]` | n chunks of 256 bytes on `mix` (a walk of the constant bytes, a table made at stamp 1 + seed % 2, from the shared bytes), then each result on `fold` (one byte); the answer is "n:hash" of the folds in chunk order |
## | `[]` | no chunks: "zero" |
## | `[254, n]` | n chunks on `poke`, which writes into its shared bytes: each chunk must still see the shared bytes of the step (F9) |
## | `[253, n]` | n chunks on `long`, which loops for a long time (a close in a fork) |
## | `[255, n]` | as `[seed, n]`, but chunk 1 crashes |
##
## The chunk sizes come from the message only, never from the lane count.
Fan := [].{

	Model : { log : List(Str), note : Str }

	init : {} -> Fan.Model
	init = |{}| { log: [], note: "" }

	service : Worker.Service
	service = Worker.forking("fan", |_| Ok(0), step, kernels)

	entries : List(Worker.Entry)
	entries = [Worker.entry(echo), Worker.entry(spin)]

	## The messages of `#fork`: two phases with many chunks, none, one, a new stamp, writes
	## into the shared bytes, a few chunks.
	messages : List(List(U8))
	messages = [[1, 24], [], [2, 1], [3, 40], [254, 16], [5, 4]]

	## The buttons and the log in a `column` element with the log in a `line` element.
	view_of : Str, Str -> View(Fan.Model)
	view_of = |column, line|
		View.el(
			column,
			[],
			[
				button("fork", fork!),
				button("close", |io| close!(io, 250)),
				button("close-one", |io| close!(io, 50)),
				button("lanes", lanes!),
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)
}

kernels : List(Worker.Kernel)
kernels = [
	Worker.kernel("mix", |consts| consts, |table, shared, chunk| (table, mix(table, shared, chunk))),
	Worker.kernel("fold", |_| {}, |c, _, chunk| (c, [(chunk.fold(1, |a, b| (a * 31 + b.to_u64()) % 251)).to_u8_wrap()])),
	Worker.kernel("poke", |_| {}, |c, shared, chunk| (c, poke(shared, chunk))),
	Worker.kernel("long", |_| {}, |c, _, chunk| (c, [long(chunk)])),
]

## Each byte goes through the table, offset by the hash so far; a first byte of 255 crashes.
mix : List(U8), List(U8), List(U8) -> List(U8)
mix = |table, shared, chunk| {
	if chunk.first() == Ok(255) {
		crash "boom in a chunk"
	}
	var $h = (shared.get(0) ?? 0).to_u64()
	var $out = List.with_capacity(chunk.len())
	for b in chunk {
		v = table.get((b.to_u64() + $h) % 256) ?? 0
		$out = $out.append(v)
		$h = (v.to_u64() + $h * 7) % 1021
	}
	$out
}

## The first shared byte before a write of the chunk's byte into it (the last use of the shared
## bytes, so Roc writes in place when it may), and the byte written.
poke : List(U8), List(U8) -> List(U8)
poke = |shared, chunk| {
	old = shared.get(0) ?? 0
	match shared.set(0, chunk.first() ?? 0) {
		Ok(wrote) => [old, wrote.get(0) ?? 0]
		Err(_) => [old]
	}
}

## 30 million steps of a hash: long against a message round trip, finite.
long : List(U8) -> U8
long = |chunk| {
	var $h = (chunk.first() ?? 0).to_u64()
	var $i = 0
	while $i < 30_000_000 {
		$h = ($h * 31 + $i) % 1_000_003
		$i = $i + 1
	}
	($h % 256).to_u8_wrap()
}

## A permutation of the bytes for a stamp.
table_of : U64 -> List(U8)
table_of = |stamp| {
	var $t = List.with_capacity(256)
	var $i = 0
	while $i < 256 {
		$t = $t.append((($i * 167 + stamp * 13) % 256).to_u8_wrap())
		$i = $i + 1
	}
	$t
}

## Chunk `i` of a message: 256 bytes of the seed and the index; chunk 1 of seed 255 starts
## with 255.
chunk_of : U64, U64 -> List(U8)
chunk_of = |seed, i| {
	var $c = List.with_capacity(256)
	var $j = 0
	while $j < 256 {
		$c = $c.append((($j * 31 + i * 17 + seed * 5) % 251).to_u8_wrap())
		$j = $j + 1
	}
	if (seed == 255 and i == 1) ($c.set(0, 255) ?? []) else $c
}

step : U64, List(U8) -> Worker.Turn(U64)
step = |st, msg| {
	seed = (msg.get(0) ?? 0).to_u64()
	n = (msg.get(1) ?? 0).to_u64()
	var $chunks = []
	var $i = 0
	while $i < n {
		$chunks = $chunks.append(if (seed == 254 or seed == 253) [$i.to_u8_wrap()] else chunk_of(seed, $i))
		$i = $i + 1
	}
	if msg.is_empty() {
		Fork({ kernel: "mix", stamp: 1, consts: table_of(1), shared: [], chunks: [], state: st, join: |s, j| Done(s, if (j.results.is_empty()) "zero".to_utf8() else []) })
	} else if seed == 254 {
		Fork({ kernel: "poke", stamp: 0, consts: [], shared: [9, 8], chunks: $chunks, state: st, join: |s, j| Done(s + 1, poked(j.results).to_utf8()) })
	} else if seed == 253 {
		Fork({ kernel: "long", stamp: 0, consts: [], shared: [], chunks: $chunks, state: st, join: |s, j| Done(s + 1, "long:${j.results.len().to_str()}".to_utf8()) })
	} else {
		stamp = 1 + seed % 2
		Fork({
			kernel: "mix",
			stamp,
			consts: table_of(stamp),
			shared: [seed.to_u8_wrap(), 9, 8, 7],
			chunks: $chunks,
			state: st,
			join: |s, j| Fork({
				kernel: "fold",
				stamp: 0,
				consts: [],
				shared: j.shared,
				chunks: j.results,
				state: s,
				join: |s2, j2| {
					h = j2.results.fold(7, |a, r| (a * 131 + (r.get(0) ?? 0).to_u64()) % 1_000_000_007)
					Done(s2 + 1, "${j2.results.len().to_str()}:${h.to_str()}".to_utf8())
				},
			}),
		})
	}
}

## "poke:K/N": K of the N chunks saw the shared byte 9 and wrote their own byte.
poked : List(List(U8)) -> Str
poked = |results| {
	var $k = 0.U64
	var $i = 0.U64
	for r in results {
		if r == [9, $i.to_u8_wrap()] {
			$k = $k + 1
		}
		$i = $i + 1
	}
	"poke:${$k.to_str()}/${results.len().to_str()}"
}

## "same" when `answers` are the answers of `msgs` in Roc with no host (`Worker.run_turn`, the
## sequential path), else "differ".
same : List(List(U8)), List(Str) -> Str
same = |msgs, answers| {
	var $st = 0
	var $want = []
	for msg in msgs {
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
	if (answers == $want) "same" else "differ"
}

# A job: the input bytes back (a move of the job's answer, F8).
echo : Worker.Job(List(U8), List(U8))
echo = Worker.job("echo", Codec.msgpack({}), Codec.msgpack({}), |b| b)

# Loops forever; no allocation. A timeout stops it (and on the web ends its lane).
spin : Worker.Job(U64, U64)
spin = Worker.job(
	"spin",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|n| {
		var $i = 0.U64
		var $acc = 0.U64
		while n == 0 or $i < n {
			$acc = $acc.bitwise_xor($i)
			$i = $i + 1
		}
		$acc
	},
)

say! : Io(Fan.Model), Str => Try({}, [Canceled])
say! = |io, line| {
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

# The test path: one message to the service and its answer.
call! : Io(Fan.Model), Worker.Port, List(U8) => Try(Str, Worker.Error)
call! = |io, port, bytes| {
	a = io.op!(152, Worker.port_id(port).to_u64(), "", bytes)
	if a.status == 200 {
		Ok(Str.from_utf8(a.body) ?? "?")
	} else if a.status == 11 {
		Err(Lost(a.text))
	} else {
		Err(Refused)
	}
}

shown : Try(Str, Worker.Error) -> Str
shown = |r|
	match r {
		Ok(s) => s
		Err(e) => Worker.message(e)
	}

# The messages, a crash in a chunk, a message after it, the sequential answers, and a job.
fork! : Io(Fan.Model) => Try({}, [Canceled])
fork! = |io|
	match Worker.open!(io, Fan.service, []) {
		Ok(port) => {
			var $out = []
			for msg in Fan.messages {
				$out = $out.append(shown(call!(io, port, msg)))
			}
			boom = shown(call!(io, port, [255, 3]))
			after = shown(call!(io, port, [1, 2]))
			echoed = match Worker.ask!(io, {}, echo, [1, 2, 3]) {
				Ok(b) => Str.join_with(b.map(|x| x.to_str()), "")
				Err(e) => Worker.message(e)
			}
			say!(io, "fork: ${Str.join_with($out, " ")} ${boom} ${after} ${same(Fan.messages, $out)} echo ${echoed}")
		}
		Err(e) => say!(io, "fork: ${Worker.message(e)}")
	}

# A close while a long fork runs (or before it starts): its answer is refused either way. A
# fork on another port runs meanwhile; after the close a new port forks with the right bytes.
# A fork that ends before the close gives its answer, so the long fork has `n` slow chunks.
# `#close` uses 250, about 2 s on the 16 lanes of a page: with 40 it ended first now and then on a
# loaded machine. `#close-one` uses 50, for a pool of one lane, where 250 take longer than
# `await-work` waits.
close! : Io(Fan.Model), U8 => Try({}, [Canceled])
close! = |io, n|
	match (Worker.open!(io, Fan.service, []), Worker.open!(io, Fan.service, [])) {
		(Ok(a), Ok(b)) => {
			io.run!(
				|io2| {
					r = shown(call!(io2, a, [253, n]))
					io2.write!(|m| { ..m, note: r })
					Ok({})
				},
			)
			small = shown(call!(io, b, [6, 8]))
			Worker.close!(io, a)
			Worker.close!(io, b)
			closed = io.when!(|m| if (m.note == "") Err({}) else Ok(m.note))?
			after =
				match Worker.open!(io, Fan.service, []) {
					Ok(c) => {
						x = shown(call!(io, c, [1, 24]))
						Worker.close!(io, c)
						x
					}
					Err(e) => Worker.message(e)
				}
			say!(io, "close: ${small} ${closed} ${after} ${same([[6, 8]], [small])}")
		}
		_ => say!(io, "close: no open")
	}

# The web lanes during a job (F5): a fork of slow chunks runs while a job that never ends takes a
# lane, which its timeout then ends. The fork's chunks on that lane run elsewhere, so the fork
# answers before the job times out.
lanes! : Io(Fan.Model) => Try({}, [Canceled])
lanes! = |io|
	match Worker.open!(io, Fan.service, []) {
		Ok(port) => {
			io.run!(
				|io2| {
					r = shown(call!(io2, port, [253, 12]))
					say!(io2, "lanes fork: ${r}")
				},
			)
			io.sleep!(100)?
			j = match Worker.ask!(io, { timeout_ms: 3000 }, spin, 0) {
				Ok(n) => n.to_str()
				Err(e) => Worker.message(e)
			}
			say!(io, "lanes job: ${j}")
		}
		Err(e) => say!(io, "lanes: ${Worker.message(e)}")
	}

button : Str, (Io(Fan.Model) => Try({}, [Canceled])) -> View(Fan.Model)
button = |id, task!|
	View.el(
		"button",
		[
			Static("id", id),
			On(
				"click",
				0,
				With(
					|s, _, _, _, ctx| {
						ctx.run!(task!)
						s
					},
				),
			),
		],
		[View.text(id)],
	)
