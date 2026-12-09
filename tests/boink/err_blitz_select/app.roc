app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

# NV1b: only the platform line is read: it makes the template of this directory a Blitz
# template. The template has errors, so this app does not build.
