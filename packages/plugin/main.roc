## The API of a Roc boink plugin (PL1): the hook record
## `BoinkPlugin.Plugin`, and `BoinkPlugin.use`, the one call of an app's `Build.roc` for a
## Roc plugin; and `Build`, the value `Build.roc` gives (its plugins and its web output),
## with the `Web`, `Server` and `MacBundle` builders. A plugin package and `Build.roc` import it as `plugin`; the boink
## plugin platform (platforms/plugin) runs the hooks.
package
	[BoinkPlugin, Build, MacBundle, Npm, Server, Web]
	{
		roc: "nightly-2026-12-28-23ebd0a",
	}
