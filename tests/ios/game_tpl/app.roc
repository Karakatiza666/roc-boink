app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/ios/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.Template
import core.View
import Page

# A game in the simulator (tests/ios/game_check.py): each turn draws a red picture on the surface, whose shade
# changes every 40 turns, so that screenshots show that new pictures arrive. The game keeps what it saw of the fingers, the texts of the page, the sound and the time.
Model : Page.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "screen", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

game_lens : Lens(Model, Page.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Page.World, Frame.Input -> Page.World
step = |w, input| {
	c = input.controls
	fingers = c.fold_touches(
		w.fingers,
		|l, t|
			if t.canceled {
				l.append("${t.id.to_str()} canceled")
			} else if t.ended {
				l.append("${t.id.to_str()} up")
			} else if t.began {
				l.append("${t.id.to_str()} down ${t.x.to_str()},${t.y.to_str()}")
			} else {
				l
			},
	)
	audio =
		match input.audio.status {
			Off => "off"
			Locked => "locked"
			Running => "running"
		}
	faults = input.reports.fold(w.faults, |n, _| n + 1)
	# A time that jumps after a pause would give more than 8 steps.
	time = Frame.advance(w.clock, input.now_ns)
	# The first turn after more than 3 s with no turn: its time difference and its steps.
	pause = if (input.gap_ns > 3_000_000_000) "${(input.gap_ns // 1_000_000).to_str()} ms ${time.steps.to_str()} steps" else w.pause
	mouse = if (c.button_down(Primary)) "down" else "up"
	{ ..w, turns: w.turns + 1, drawn: w.drawn + w.surface.len(), fingers, audio, faults, mouse, heard: input.mail.told(w.heard, |all, text| all.append(text)), clock: time.clock, steps: w.steps + time.steps.to_u64(), back: if (input.now_ns < w.clock.last_ns) w.back + 1 else w.back, pause }
}

out : Page.World -> Frame.Out
out = |w| {
	shade = if (w.turns // 40 % 2 == 0) 1 else 0.8
	commands =
		match w.surface {
			[s] => Encoder.new({}).begin_pass(Screen(s), Clear({ r: shade, g: 0, b: 0, a: 1 }), NoDepth).end_pass().bytes()
			_ => []
		}
	{ commands, changed: 0, run: Continue, on_arrival: Bool.False }
}
