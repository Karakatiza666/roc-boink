## Boink UI (milestone M5 of the Blitz platform, docs/gpu/blitz-design.md 8.3): a
## `packages/html` companion with the controls Blitz does not have or that every app
## writes again: select, dialog, menu, toasts, table, tree view, colour picker, slider. Roc views
## and plain CSS (`Ui.css`, custom properties `--ui-*` that Tailwind or an app restyles),
## the same on the web and on the Blitz host. Each has keyboard access and ARIA roles.
## Release name `roc-boink-html-widgets`; apps import it as `ui`.
package
	[Ui]
	{
		core: "../core/main.roc",
		html: "../html/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
