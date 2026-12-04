app [Model, init!, view] { pf: platform "platform/main.roc" }

import pf.View

Model : { on : Bool }

init! = |_| { on: Bool.False }

view : View(Model)
view = View.Show(|_| "1", View.Text("x"))
