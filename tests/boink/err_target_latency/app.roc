app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

# Only the platform line is read: it makes the template of this directory a DVUI template.
# The template has an error, so this app does not build.
