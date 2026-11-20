## Shpadoinkle DVUI (layer 3): the desktop frontend. Windows, containers,
## layout and style props, widgets and typed events that the desktop platform
## (`platforms/desktop`) renders with DVUI, plus the core structure
## combinators and task nodes, re-exported (docs/gpu/DESIGN.md 4.9).
## `Dvui` is the vocabulary, `Prop` the typed prop of a widget kind, `Style`
## a shareable look, `Color` and `Theme` typed colors and seed themes, `Icon`
## the built-in icon names, `Asset` an image or font compiled into the app.
## Release name `shpadoinkle-dvui`; apps import it as `dvui`.
package
	[Asset, Color, Dvui, Icon, Prop, Style, Theme]
	{
		core: "../core/main.roc",
		roc: "nightly-2026-11-15-f25da45",
	}
