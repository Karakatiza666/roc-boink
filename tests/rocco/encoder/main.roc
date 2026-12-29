## The command words of `stage`, and of the draws in it, against the command list of core
## (`Encoder`): the same calls give the same bytes. The compute words of `gpu` are checked on
## WebGPU by ../particles. Run by the ci.sh step `rocco`: roc test tests/rocco/encoder/main.roc
## (after scripts/fetch-rocconstein.sh).
package
	[Golden]
	{
		core: "../../../packages/core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		stage: "../../../.tmp/rocconstein/packages/stage/main.roc",
	}
