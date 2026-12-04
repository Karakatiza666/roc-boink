## Boink macOS (layer 3): the macOS frontend. The vocabulary of the `ui-*`
## AppKit views that the macOS platform (`platforms/macos`) shows: the look
## types and their encoders, shortcut keys, and `View.node` builders with
## typed props (`Mac`). Its boink schema is `boink.zon` beside this file
## (docs/TEMPLATE_TARGETS.md 3.5). Apps import it as `macos`.
package
	[Mac, MacAnim]
	{
		core: "../core/main.roc",
		roc: "nightly-2026-11-30-67e986d",
	}
