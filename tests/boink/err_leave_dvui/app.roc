app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

# RT11: only the platform line is read: it makes the template of this directory a DVUI template,
# which refuses `<boink:leave>`. The template has errors, so this app does not build.
