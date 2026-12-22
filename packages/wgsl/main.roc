## A WGSL compute-kernel translator: a pure Roc function in, WGSL text and its buffer layout
## out, during `roc build`. It needs the reify compiler (`nightly-reify-2026-12-17-5d267c7`)
## and is an optional package: Boink takes WGSL text and a layout, and hand-written WGSL
## works with no translator. `Interp` runs the same description on the CPU. Integer `+`, `-`
## and `*` wrap in the WGSL kernel and crash on overflow when Roc runs the kernel on the CPU.
package
	[Interp, Wgsl]
	{
		roc: "nightly-reify-2026-12-17-5d267c7",
	}
