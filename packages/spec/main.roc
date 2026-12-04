## Boink specs (docs/BOINK_SPECS.md): the `.scm` spec language. `Scm` reads
## the s-expressions, `Step` gives them meaning (the typed steps of every
## runner), `Emit` writes and reads the canonical step lines the Blitz and
## DVUI drivers take (`tests/spec/emit.roc`); `Dom` and `Native` run a spec
## on core's `TestHost` (the native runner). No platform dependency.
## Release name `boink-spec`; apps and runners import it as `spec`.
package
	[Dom, Emit, Native, React, Scm, Step]
	{
		roc: "nightly-2026-11-30-67e986d",
		core: "../core/main.roc",
	}
