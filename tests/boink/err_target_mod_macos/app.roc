app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

# JF4: only the platform line is read (run.sh): it makes the template of this directory a
# macOS template. The template has an error, so this app does not build.
