app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.Template
import core.View
import Devices

# The devices, files, sounds, saves and text of the macOS engine: tests/macos/devices.steps with
# libboink_media, devices-nolib.steps without it. The game keeps what the last vsync turn saw.
Model : Devices.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Devices.init!(args, ctx)

view : View(Model)
view = Devices.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Devices.ops

game_lens : Lens(Model, Devices.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Devices.World, Frame.Input -> Devices.World
step = |w, input| {
	audio =
		match input.audio.status {
			Off => "off"
			Locked => "locked"
			Running => "running"
		}
	{ seen: seen(input.controls), audio, posts: [], list: posted(w.posts) }
}

out : Devices.World -> Frame.Out
out = |w| { commands: w.list, changed: 0, run: Continue, on_arrival: Bool.False }

posted : List((U32, List(U32))) -> List(U8)
posted = |posts|
	if posts.is_empty() {
		[]
	} else {
		posts.fold(Encoder.new({}), |e, (port, words)| e.post(port, 0, words.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? []))).bytes()
	}

seen : Controls -> Str
seen = |c| {
	flags = [
		("W", c.key_down(KeyW)),
		("+W", c.key_pressed(KeyW)),
		("-W", c.key_released(KeyW)),
		("primary", c.button_down(Primary)),
		("+primary", c.button_pressed(Primary)),
		("-primary", c.button_released(Primary)),
		("locked", c.pointer_locked()),
		("focused", c.focused()),
	].fold([], |l, (name, on)| if (on) l.append(name) else l)
	at = c.pointer()
	d = c.mouse_delta()
	wheel = c.wheel()
	pads = [0.U64, 1, 2, 3].fold(
		[],
		|l, i| {
			p = c.pad(i)
			if p.connected {
				family =
					match p.family {
						Xbox => "xbox"
						PlayStation => "playstation"
						Nintendo => "nintendo"
						Steam => "steam"
						Other => "other"
					}
				l.append("${i.to_str()} ${family} buttons ${c.more_word(41 + 8 * i).to_str()}")
			} else {
				l
			}
		},
	)
	touches = c.fold_touches(
		[],
		|l, t| {
			phase = if (t.canceled) "canceled" else if (t.ended) "ended" else if (t.began) "began" else "held"
			l.append("${t.id.to_str()} ${phase} ${t.x.to_str()},${t.y.to_str()}")
		},
	)
	virtual = "${c.more_word(35).to_str()} ${c.more_word(36).to_str()} ${c.more_word(37).to_str()}"
	labels = c.word(22).shr_zf_wrap(8).bitwise_and(255)
	"${Str.join_with(flags, " ")}; at ${at.x.to_str()},${at.y.to_str()} moved ${d.dx.to_str()},${d.dy.to_str()}; wheel ${wheel.dx.to_str()},${wheel.dy.to_str()} zoom ${wheel.zoom.to_str()}; pads [${Str.join_with(pads, ", ")}]; touches [${Str.join_with(touches, ", ")}]; virtual ${virtual}; labels ${labels.to_str()}"
}
