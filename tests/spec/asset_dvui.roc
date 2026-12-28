app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import AssetPage

# tests/spec/specs/asset_files.scm and asset_upload.scm on DVUI (AssetPage.roc).
Model : AssetPage.Model

main = App.{ init!, view: AssetPage.view_in("column", "label") }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| AssetPage.init!(args, ctx)
