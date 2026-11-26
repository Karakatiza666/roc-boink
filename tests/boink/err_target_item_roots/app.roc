# T11: only the platform line is read (run.sh): it makes the templates of this directory
# macOS templates (the platform itself is step T12).
app [Model, init!, view] {
	pf: platform "../../../platforms/macos/main.roc",
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
}
