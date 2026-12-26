## The particle cases of the GPU twin check: the compute words that `gpu` writes into core's
## `Encoder` run on WebGPU and give the buffers of the CPU executor. `ParticlesCases` prints the
## cases; ../web.sh replays them with tests/gpu/run.mjs of the rocconstein checkout. `Rec` is a
## copy of tests/gpu/Rec.roc of rocconstein (`case` and the JSON helpers).
package
	[ParticlesCases, Rec]
	{
		core: "../../../packages/core/main.roc",
		fx: "../../../.tmp/rocconstein/packages/particles/main.roc",
		rbdraw: "../../../.tmp/rocconstein/packages/draw/main.roc",
		rbgpu: "../../../.tmp/rocconstein/packages/gpu/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
