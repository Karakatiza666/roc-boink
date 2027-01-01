app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import AssetPage

# tests/spec/specs/asset_files.scm and asset_upload.scm on the web (AssetPage.roc).
Model : AssetPage.Model

main = App.{ init!, view: AssetPage.view_in("main", "p") }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| AssetPage.init!(args, ctx)
