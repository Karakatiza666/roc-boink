app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import VoiceMemo

# The microphone, a recording, its waveform and its playback (core Media) as a .boink template on
# the macOS platform. `boink build` compiles VoiceMemo.boink to VoiceMemo.roc in a staged copy
# (.boink/), then builds the app.
Model : VoiceMemo.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| VoiceMemo.init!(args, ctx)

view : View(Model)
view = VoiceMemo.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = VoiceMemo.ops
