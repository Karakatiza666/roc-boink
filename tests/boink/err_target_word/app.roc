app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
}

# T7: only the platform line is read (run.sh): it makes the templates of this directory
# DVUI templates. The templates have errors, so this app does not build.
