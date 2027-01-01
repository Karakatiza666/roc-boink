## A deep-zoom Mandelbrot in pure Roc: the reference orbit, the GPU kernels and their CPU
## twins, the bilinear approximation table, and the render loop. It imports `core` (the command list and the
## GPU types) and no platform, so it runs on every platform that has a GPU handle (`core.Gpu`,
## or a fake).
package
	[Bla, Camera, Check, Cpu, Kernels, Levels, Math, Orbit, Paint, Render, Rest, Sampler, Samples, Series]
	{
		bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.2/GF5UGP98BN1RekecLkpGTx2zDgpSQf1UxWozovFeMk2i.tar.zst",
		core: "https://github.com/Karakatiza666/roc-boink/releases/download/0.0.9/roc-boink-core-9hqsWxPftiNhrMC8VG1Sbwwc3pF58W48726KHk7h1jtR.tar.zst",
		floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.1/A8bKnpcZ6uxcRnyEDW9kecojKZVj9k24k4KpfaWsEdqm.tar.zst",
		roc: "nightly-2026-12-31-c54e76d",
	}
