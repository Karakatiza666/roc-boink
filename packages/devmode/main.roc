## devmode: what a package does only in a build of `boink dev`. A package declares it as
## `devmode: "../devmode/main.roc"`. `boink dev` builds with `on/main.roc` in its place, so a
## release build has no byte of the code that only `DevMode` calls.
package
	[DevMode]
	{
		core: "../core/main.roc",
		roc: "nightly-2026-12-31-c54e76d",
	}
