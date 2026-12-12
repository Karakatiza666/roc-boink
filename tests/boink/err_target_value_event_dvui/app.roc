app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

# EV5: only the platform line is read (run.sh): it makes the template of this directory a
# DVUI template. Bad.boink has errors, so this app does not build.
