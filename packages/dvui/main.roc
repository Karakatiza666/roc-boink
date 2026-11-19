## Shpadoinkle DVUI (layer 3): the desktop frontend. Windows, containers,
## layout and style props, widgets and typed events that the desktop platform
## (`platforms/desktop`) renders with DVUI, plus the core structure
## combinators and task nodes, re-exported (docs/gpu/DESIGN.md 4.9).
## Release name `shpadoinkle-dvui`; apps import it as `dvui`.
package [Dvui] {
	core: "../core/main.roc",
	roc: "nightly-2026-11-15-f25da45",
}
