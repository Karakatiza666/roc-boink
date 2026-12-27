import core.Worker

## A forking service with many chunks of work, for the web fork pool (tests/e2e/service_web.mjs:
## pool sizes 1 and 4, shuffle mode, a lane memory bound, a close in a fork). A message
## [seed, n, rounds] forks n chunks of 1024 bytes on the kernel `mix` (`rounds` walks of a table:
## the constant bytes, at stamp 1 + seed % 2; the shared bytes are 16 bytes of the seed), then
## each result on the kernel `sum` (2 bytes), and answers "n:hash" of the sums in chunk order.
## The chunk sizes depend on the message only, never on the lane count.
Wide := [].{

	service : Worker.Service
	service = Worker.forking("wide", |_| Ok(0), step, kernels)

	## The messages of the test: many chunks, few, none, one, many with a new stamp.
	messages : List(List(U8))
	messages = [[1, 64, 8], [2, 3, 8], [3, 0, 8], [4, 1, 8], [5, 40, 8], [6, 96, 4]]

	## "same" when `answers` are the answers of `messages` in Roc with no host (`Worker.run_turn`).
	same : List(Str) -> Str
	same = |answers| {
		var $st = 0
		var $want = []
		for msg in messages {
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
}

kernels : List(Worker.Kernel)
kernels = [
	Worker.kernel("mix", |consts| consts, |table, shared, chunk| (table, mix(table, shared, chunk))),
	Worker.kernel("sum", |_| {}, |c, _, chunk| (c, sum(chunk))),
]

## `rounds` walks over the chunk: each byte goes through the table, offset by the byte before.
mix : List(U8), List(U8), List(U8) -> List(U8)
mix = |table, shared, chunk| {
	rounds = (chunk.first() ?? 0).to_u64()
	var $c = chunk.drop_first(1)
	var $r = 0
	while $r < rounds {
		var $out = List.with_capacity($c.len())
		var $h = (shared.get($r % 16) ?? 0).to_u64()
		for b in $c {
			v = table.get((b.to_u64() + $h) % 256) ?? 0
			$out = $out.append(v)
			$h = (v.to_u64() + $h * 7) % 1021
		}
		$c = $out
		$r = $r + 1
	}
	$c
}

## Two bytes of a hash of the chunk.
sum : List(U8) -> List(U8)
sum = |chunk| {
	h = chunk.fold(1, |a, b| (a * 31 + b.to_u64()) % 65521)
	[(h // 256).to_u8_wrap(), (h % 256).to_u8_wrap()]
}

## A permutation of the bytes for a stamp.
table_of : U64 -> List(U8)
table_of = |stamp| {
	var $t = []
	var $i = 0
	while $i < 256 {
		$t = $t.append((($i * 167 + stamp * 13) % 256).to_u8_wrap())
		$i = $i + 1
	}
	$t
}

## Chunk `i` of a message: its rounds, then 1024 bytes of the seed and the index.
chunk_of : U64, U64, U64 -> List(U8)
chunk_of = |seed, rounds, i| {
	var $c = [rounds.to_u8_wrap()]
	var $j = 0
	while $j < 1024 {
		$c = $c.append((($j * 31 + i * 17 + seed * 5) % 251).to_u8_wrap())
		$j = $j + 1
	}
	$c
}

step : U64, List(U8) -> Worker.Turn(U64)
step = |st, msg| {
	seed = (msg.get(0) ?? 0).to_u64()
	n = (msg.get(1) ?? 0).to_u64()
	rounds = (msg.get(2) ?? 0).to_u64()
	stamp = 1 + seed % 2
	var $chunks = []
	var $i = 0
	while $i < n {
		$chunks = $chunks.append(chunk_of(seed, rounds, $i))
		$i = $i + 1
	}
	Fork({
		kernel: "mix",
		stamp,
		consts: table_of(stamp),
		shared: List.repeat(seed.to_u8_wrap(), 16),
		chunks: $chunks,
		state: st,
		join: |s, j| Fork({
			kernel: "sum",
			stamp: 0,
			consts: [],
			shared: j.shared,
			chunks: j.results,
			state: s,
			join: |s2, j2| {
				h = j2.results.fold(7, |a, r| (a * 131 + (r.get(0) ?? 0).to_u64() * 256 + (r.get(1) ?? 0).to_u64()) % 1_000_000_007)
				Done(s2 + 1, "${j2.results.len().to_str()}:${h.to_str()}".to_utf8())
			},
		}),
	})
}
