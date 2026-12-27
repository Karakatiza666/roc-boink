## A second forking service: its kernels have other context types (List(U8) and {}).
import pf.W

Wide := [].{
	service : W.Service
	service = W.forking("wide", |_| Ok(0), |s, _| Done(s, []), kernels)
}

kernels : List(W.Kernel)
kernels = [
	W.kernel("mix", |consts| consts, |t, _, chunk| (t, chunk.drop_first(1))),
	W.kernel("sum", |_| {}, |c, _, chunk| (c, [0].concat(chunk))),
]
