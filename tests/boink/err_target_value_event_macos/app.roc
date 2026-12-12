app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

# EV5: only the platform line is read (run.sh): it makes the templates of this directory
# macOS templates. Bad.boink has errors, so this app does not build.
