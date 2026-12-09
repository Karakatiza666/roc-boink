app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_file, prop_of, text, text_of]
import core.View
import core.Ctx

# A file input whose `value` the model holds (tests/parity/specs/file_clear.scm, on the web and
# Blitz hosts). The pick keeps the value the input has (HTML 4.10.5.4, the "filename" mode:
# "C:\fakepath\" and the first file's name), so its write changes nothing; Clear writes the
# empty string, which empties the input's list of selected files.
Model : { file : Str, name : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { file: "", name: "none" }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("input", [attr("type", "file"), attr("id", "pick"), prop_of("value", |m| m.file), on_file(|f, m| { ..m, file: "C:\\fakepath\\${f.name}", name: f.name })], []),
			el("p", [attr("id", "name")], [text_of(|m| m.name)]),
			el("button", [attr("id", "clear"), on_click(|m| { ..m, file: "" })], [text("Clear")]),
		],
	)
