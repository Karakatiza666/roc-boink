## A deep-zoom Mandelbrot in pure Roc: the reference orbit, the GPU kernels and their CPU
## twins, the bilinear approximation table, and the render loop. It imports neither core nor a platform, so it runs on every
## platform that has a GPU handle (`core.Gpu`, or a fake).
package
	[Bla, Camera, Cpu, Kernels, Math, Orbit, Render]
	{
		bigfloat: "../bigfloat/main.roc",
		floatexp: "../floatexp/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
