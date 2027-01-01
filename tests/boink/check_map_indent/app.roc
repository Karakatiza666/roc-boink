app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import Page

# The report names the lines and columns of the indented scripts.
Model : Page.Model

main = App.{ init!: Page.init!, view: Page.view }
