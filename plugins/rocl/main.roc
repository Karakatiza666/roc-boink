## The plugin of boink for `.rocl` files: declared trees, such as levels, scripts and input maps.
## `Yard.rocl` beside the app file becomes the Roc module `Yard`. An app names the plugin in its
## `Build.roc`.
package
	[Rocl]
	{
		plugin: "../../packages/plugin/main.roc",
		rocl: "../../packages/rocl/main.roc",
	}
