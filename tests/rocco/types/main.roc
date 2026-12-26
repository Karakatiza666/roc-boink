## The Boink values that rocconstein takes by `where` clauses: a type check (roc check) and a
## run (roc test) that they fit. Run by the ci.sh step `rocco`.
package
	[Types]
	{
		core: "../../../packages/core/main.roc",
		fx: "../../../.tmp/rocconstein/packages/particles/main.roc",
		input: "../../../.tmp/rocconstein/packages/input/main.roc",
		phys: "../../../.tmp/rocconstein/packages/phys/main.roc",
		rbgpu: "../../../.tmp/rocconstein/packages/gpu/main.roc",
		roc: "nightly-2026-12-16-0107675",
		rocco: "../../../packages/rocco/main.roc",
		worker: "../../../.tmp/rocconstein/packages/phys-worker/main.roc",
	}
