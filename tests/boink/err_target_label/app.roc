app [Model, init!, view] {
	pf: platform "../../../platforms/macos/main.roc",
	core: "../../../packages/core/main.roc",
}

# AX4: only the platform line is read (run.sh): it makes the templates of this directory
# macOS templates. The templates have errors, so this app does not build.
