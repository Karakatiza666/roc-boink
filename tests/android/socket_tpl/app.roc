app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Socket

# tests/android/socket.steps.
Model : Socket.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Socket.init!(args, ctx)

view : View(Model)
view = Socket.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Socket.ops
