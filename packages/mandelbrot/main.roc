## A deep-zoom Mandelbrot in pure Roc: the reference orbit, the GPU kernels and their CPU
## twins, the bilinear approximation table, and the render loop. It imports `core` (the command list and the
## GPU types) and no platform, so it runs on every platform that has a GPU handle (`core.Gpu`,
## or a fake).
package
	[Bla, Camera, Cpu, Kernels, Math, Orbit, Render]
	{
		bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
		core: "../core/main.roc",
		floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst",
		roc: "nightly-2026-12-16-0107675",
	}
