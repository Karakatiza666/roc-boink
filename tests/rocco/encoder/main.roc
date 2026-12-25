## "GPU words v1": the command words of the draw encoder of rocconstein (`Pen`, reached through
## `Draw`) against the command list of core (`Encoder`): the same records, the same words. The
## compute words of `gpu` are checked on WebGPU by ../particles. Run by the ci.sh step `rocco`:
## roc test tests/rocco/encoder/main.roc (after scripts/fetch-rocconstein.sh).
package
	[Golden]
	{
		core: "../../../packages/core/main.roc",
		draw: "../../../.tmp/rocconstein/packages/draw/main.roc",
		rb: "../../../.tmp/rocconstein/packages/core/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
