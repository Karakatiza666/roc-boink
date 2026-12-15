app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/ios/main.roc",
}

# A2: only the platform line is read: it makes the templates of this directory iOS
# templates. The templates have errors, so this app does not build.
