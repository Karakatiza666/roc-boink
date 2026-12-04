app [Model, init!, view] { pf: platform "platform/main.roc" }

import pf.View

Model : { on : Bool }

init! = |_| { on: Bool.False }

view : View(Model)
view = View.probe("x")
