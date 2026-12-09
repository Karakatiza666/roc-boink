app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

# MAA4a: only the platform line is read (run.sh): it makes the template of this directory a
# DVUI template. The template has an error, so this app does not build.
