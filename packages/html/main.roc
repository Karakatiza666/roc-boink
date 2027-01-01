## Boink HTML (layer 3): `Html.el`, `Html.on_click`, `Html.each` and the
## other HTML names, over the core view IR, `Anim`, the CSS animation
## engine (docs/ANIMATION_ENGINES.md 2, 3), and `Ssr`, the page that a server sends. Apps use the same `core` URL as
## this package and the platform.
## Release name `roc-boink-html`; apps import it as `html`.
package
	[Anim, Html, Ssr]
	{
		core: "../core/main.roc",
		roc: "nightly-2026-12-31-c54e76d",
	}
