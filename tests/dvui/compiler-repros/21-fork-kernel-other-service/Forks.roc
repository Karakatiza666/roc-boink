## The service the host drives: "double" (context U8), then "inc" (context {}) on the results.
import pf.W

Forks := [].{
	forker : W.Service
	forker = W.forking("forker", |_| Ok(0), step, kernels)
}

kernels : List(W.Kernel)
kernels = [
	W.kernel("double", |consts| consts.len().to_u8_wrap(), |c, shared, chunk| (c, chunk.map(|b| b * 2 + c + shared.len().to_u8_wrap()))),
	W.kernel("inc", |_| {}, |c, _, chunk| (c, chunk.map(|b| b + 1))),
]

step : U64, List(U8) -> W.Turn(U64)
step = |n, msg|
	Fork({
		kernel: "double",
		stamp: 1,
		consts: [0, 0],
		shared: [5],
		chunks: msg.map(|b| [b]),
		state: n,
		join: |k, j| Fork({ kernel: "inc", stamp: 1, consts: [], shared: j.shared, chunks: j.results, state: k, join: |k2, j2| Done(k2, Str.join_with(j2.results.map(|r| (r.first() ?? 0).to_str()), " ").to_utf8()) }),
	})
