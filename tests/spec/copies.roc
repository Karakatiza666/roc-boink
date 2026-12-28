app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../copies/platform/main.roc",
}

import core.Asset
import core.Audio
import core.Controls
import core.Encoder
import core.Frame
import core.Lens
import core.Tape
import CubePage
import pf.App

# The cases of the copy check (tests/copies/run.sh, bounds.txt). Every step has a list of `n` bytes
# and a command list in its state, and changes both. run.sh builds one program for each case, with
# the case in the line of `game`, because a real app has one loop. (In one program for all, other
# steps copied.)
#
# | Case | How the step uses `Controls` |
# | --- | --- |
# | none | it does not |
# | reads | every public read |
# | held | it keeps the one of the last turn in the model and compares |
# | chosen | an `if` picks the one of this turn or the one in the model |
# | mapped | a function with `more_word : c, U64 -> U32` reads it, as `Mapper.eval` of `input` does |
# | mapped_chosen | the same, with the argument picked by an `if` |
# | mapped_twice | the same with a pick for each call and a result that an `if` keeps or drops |
# | cube | the step of CubePage.roc, with two keys, a clock and a render pass |
# | taped | `Tape.fold` runs the step for each of three turns |
# | cues | audio commands, an `Audio.Clip` and an `Asset.Slice` in the model |
game : Frame.Loop(Model)
game = none

Game : {
	scene : [Waiting, Ready({ buffer : U64, reader : [NoReader, Reader(U64)] })],
	paused : Bool,
	angle : F32,
	seen : U64,
	clock : Frame.Clock,
	data : List(U8),
	enc : Encoder,
	last : Controls,
	mapper : Mapper,
	sounds : List(Audio.Clip),
	slice : Asset.Slice,
	tape : List(U8),
}

Mapper : { down : U32, pressed : List(U32), age : U64 }

Model : { game : Game, cube : CubePage.Model, note : Str }

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	game: {
		scene: Ready({ buffer: 3, reader: NoReader }),
		paused: False,
		angle: 0,
		seen: 0,
		clock: Frame.clock(8333333, 5),
		data: List.repeat(1, n),
		enc: Encoder.new({}),
		last: Controls.decode([], 0),
		mapper: { down: 0, pressed: List.repeat(0, 64), age: 0 },
		sounds: [{ id: 1, ns: 5, channels: 1 }, { id: 2, ns: 5, channels: 1 }],
		slice: Asset.whole({ id: 1, len: 9 }),
		tape: tape_bytes,
	},
	cube: {
		game: {
			scene: Ready({
				vertices: { id: 1, len: 576 },
				indices: { id: 2, len: 72 },
				uniform: { id: 3, len: 16 },
				group: { id: 4 },
				pipeline: { id: 5 },
				target: Screen({ id: 6, width: 64, height: 64, mode: Target }),
				depth: { id: 7, width: 64, height: 64, format: Depth32 },
				width: 64,
				height: 64,
				reader: NoReader,
			}),
			angle: 0,
			before: 0,
			shown: 0,
			clock: Frame.clock(8333333, 5),
			paused: False,
			frames: 0,
			key_frame: 0,
			center: 0,
			reads: 0,
			skipped: 0,
			invalid: 0,
			enc: Encoder.new({}),
			omit: False,
			changed: 0,
		},
		note: "",
	},
	note: "",
}

turn : Model, U64, List(U8) -> Model
turn = |m, _, fixed| Frame.run(game, m, { fixed, events: [], readbacks: [], mail: [] }).model

loop_of : (Game, Frame.Input -> Game) -> Frame.Loop(Model)
loop_of = |step| Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

out : Game -> Frame.Out
out = |w| { commands: if (w.paused) [] else w.enc.bytes(), changed: w.seen, run: Continue, on_arrival: False }

none : Frame.Loop(Model)
none = loop_of(none_step)

none_step : Game, Frame.Input -> Game
none_step = |w, i| draw(tick({ ..w, seen: w.seen + 1 }, i), 1)

reads : Frame.Loop(Model)
reads = loop_of(reads_step)

reads_step : Game, Frame.Input -> Game
reads_step = |w, i| {
	c = i.controls
	turned = (if (c.key_down(KeyD)) 1.F32 else 0) - (if (c.key_pressed(KeyA)) 1 else 0) + (if (c.key_released(KeyW)) 1 else 0)
	fire = c.button_down(Primary) or c.button_pressed(Secondary) or c.button_released(Back) or (c.pointer_locked() and c.focused())
	moved = c.mouse_delta().dx + c.pointer().x + c.wheel().dy + (if (c.pad(0).connected) 1 else 0)
	fingers = c.fold_touches(0.F32, |sum, t| sum + t.x)
	draw(tick({ ..w, angle: turned + moved + fingers, seen: if (fire) i.frame else w.seen }, i), turned)
}

held : Frame.Loop(Model)
held = loop_of(held_step)

held_step : Game, Frame.Input -> Game
held_step = |w, i| {
	went = i.controls.key_down(Space) and !w.last.key_down(Space)
	draw({ ..tick(w, i), last: i.controls, seen: if (went) i.frame else w.seen }, 2)
}

chosen : Frame.Loop(Model)
chosen = loop_of(chosen_step)

chosen_step : Game, Frame.Input -> Game
chosen_step = |w, i| {
	c = if (i.frame % 3 == 0) w.last else i.controls
	draw({ ..tick(w, i), last: c, angle: if (c.key_down(KeyA)) c.pointer().x else w.angle }, 3)
}

mapped : Frame.Loop(Model)
mapped = loop_of(mapped_step)

mapped_step : Game, Frame.Input -> Game
mapped_step = |w, i| {
	mapper = eval(w.mapper, i.controls, i.gap_ns)
	draw(tick({ ..w, mapper, seen: w.seen + mapper.down.to_u64() }, i), 4)
}

mapped_chosen : Frame.Loop(Model)
mapped_chosen = loop_of(mapped_chosen_step)

mapped_chosen_step : Game, Frame.Input -> Game
mapped_chosen_step = |w, i| {
	c = if (i.controls.key_down(Escape)) w.last else i.controls
	mapper = eval(w.mapper, c, i.gap_ns)
	draw(tick({ ..w, mapper, last: i.controls, seen: w.seen + mapper.down.to_u64() }, i), 5)
}

# Reads the words of the block into kept lists.
eval : Mapper, c, U64 -> Mapper where [c.more_word : c, U64 -> U32]
eval = |{ down, pressed, age }, c, gap| {
	var $pressed = pressed
	var $down = 0.U32
	var $k = 0.U64
	while $k < 64 {
		word = c.more_word($k)
		$down = $down.bitwise_or(word)
		$pressed = $pressed.set($k, word.bitwise_and(down.bitwise_not())) ?? []
		$k = $k + 1
	}
	{ down: $down, pressed: $pressed, age: age + gap }
}

mapped_twice : Frame.Loop(Model)
mapped_twice = loop_of(mapped_twice_step)

mapped_twice_step : Game, Frame.Input -> Game
mapped_twice_step = |w, i| {
	first = eval(w.mapper, if (i.controls.pointer_locked()) i.controls else w.last, i.gap_ns)
	second = eval(first, if (i.controls.focused()) i.controls else w.last, 1)
	next = { ..tick({ ..w, mapper: second }, i), last: if (i.frame % 2 == 0) w.last else i.controls }
	draw(if (next.seen > 5) { ..next, seen: 0 } else next, 6)
}

cube : Frame.Loop(Model)
cube = Frame.loop(
	{ surface: "", at: "cube", labels: [], ui_every_ns: 0 },
	Lens.new(|m| m.cube.game, |m, f| { ..m, cube: { ..m.cube, game: f(m.cube.game) } }),
	CubePage.step,
	CubePage.out,
)

taped : Frame.Loop(Model)
taped = loop_of(taped_step)

taped_step : Game, Frame.Input -> Game
taped_step = |w, _|
	match Tape.from_bytes(w.tape) {
		Ok(t) =>
			match t.fold(w, |g, raw, hash| reads_step({ ..g, seen: hash.to_u64() }, Frame.decode(raw))) {
				Ok(g) => g
				# `?? w` would keep `w`, and the fold would copy its lists.
				Err(CutTurn(_)) => {
					crash "taped: the tape is cut"
				}
			}
		Err(_) => w
	}

cues : Frame.Loop(Model)
cues = loop_of(cues_step)

cues_step : Game, Frame.Input -> Game
cues_step = |w, i| {
	clip = w.sounds.get(i.frame % 2) ?? { id: 0, ns: 0, channels: 0 }
	slice = { ..w.slice, at: i.frame % 9 }
	ticked = tick(w, i)
	enc = ticked.enc.reset().post_header(0x80000001, i.frame, 4).u32(clip.id).u32(slice.at.to_u32_wrap())
	{ ..ticked, enc, slice, seen: if (i.audio.status == Running) 1 else ticked.seen }
}

tick : Game, Frame.Input -> Game
tick = |w, i| {
	t = Frame.advance(w.clock, i.now_ns)
	{ ..w, clock: t.clock, data: w.data.set(i.frame % w.data.len(), t.steps.to_u8_wrap()) ?? [] }
}

draw : Game, F32 -> Game
draw = |w, x|
	match w.scene {
		Waiting => w
		Ready(s) => {
			start = w.enc.reset()
			read = match s.reader {
				NoReader => start
				Reader(p) => start.dispatch({ id: p }, 1, 1).bind(p)
			}
			{ ..w, enc: read.write_header({ id: s.buffer, len: 16 }, 0, 8).f32(w.angle).f32(x) }
		}
	}

# Three turns that press and release keys.
tape_bytes : List(U8)
tape_bytes = [0x65706174.U32, 1, 20, 3, 0x00632F61, 44, 2, 0, 0, 0, 7, 0, 2, 5, 14, 9, 36, 1, 0, 0, 0, 8, 0, 14, 0, 36, 1, 0, 0, 0, 9, 0, 2, 6].fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])
