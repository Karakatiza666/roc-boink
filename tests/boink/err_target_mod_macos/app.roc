app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

# JF4: only the platform line is read (run.sh): it makes the templates of this directory
# macOS templates. Mod.boink has an error, so this app does not build.
