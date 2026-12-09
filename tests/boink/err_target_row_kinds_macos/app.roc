app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

# MAA2b: only the platform line is read (run.sh): it makes the templates of this directory
# macOS templates. The templates have errors (Ok.boink aside), so this app does not build.
