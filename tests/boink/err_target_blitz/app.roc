app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

# NV1b: only the platform line is read (run.sh): it makes the templates of this directory
# Blitz templates. The templates have errors, so this app does not build.
