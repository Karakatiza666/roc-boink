app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [el, text]

# The game of game_lines_web.mjs: each turn writes a `dbg` line and changes nothing on the page.
Model : {}

step : Model, Frame.Input -> Model
step = |m, _| {
	dbg "a turn"
	m
}

out : Model -> Frame.Out
out = |_| { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }

same : Lens(Model, Model)
same = Lens.new(|m| m, |m, f| f(m))

main = App.{ init!, view, game: Frame.loop({ surface: "", at: "", labels: [], ui_every_ns: 0 }, same, step, out) }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = el("main", [], [text("turns")])
