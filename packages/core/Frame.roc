import Controls
import Ctx
import Lens

## The frame loop of a game: a host calls it once for each display refresh. The app declares it
## as `game` of its `App`. The step is pure: it changes the part of the model that a lens names,
## and `out` gives the command list of the frame (`Encoder`) from that part.
##
## ```roc
## main = App.{ init!, view, game: Frame.loop({ surface: "board", at: "game", labels: ["score"], ui_every_ns: 0 }, game_lens, step, out) }
## ```
##
## A frame never waits. Waiting belongs to tasks, which write their results into the model
## between frames; a GPU read and the answer of a service arrive in a later turn.
##
## A turn is one call of the loop. A `Vsync` turn comes at each display refresh. When a turn
## gives `on_arrival`, the host runs an `Arrival` turn as soon as a read or an answer of a
## service arrives, before the next refresh. An arrival turn draws nothing: its command list
## must hold no render pass (a host answers `CommandInvalid` and runs nothing of the list).
Frame :: [].{

	## `surface`: the name of the target surface; "" for a loop with no surface. `at`: the path
	## of the part of the lens, as a label. `labels`: up to 63 paths under `at`; bit i of
	## `Out.changed` means that label i changed, bit 63 anything under `at`. `ui_every_ns`: the
	## shortest time between two refreshes of the view that frames cause. Such a refresh calls
	## the holes that read a path of a set bit; a bit with no label counts as bit 63.
	Spec : { surface : Str, at : Str, labels : List(Str), ui_every_ns : U64 }

	## `commands`: the command list of the turn ([] for none). `Idle` stops the loop until the
	## next write under `at`. `Wake` goes on, and refreshes the view now and not after `ui_every_ns`,
	## so that a task in `Io.when!` sees the write of this turn. `on_arrival`: run an `Arrival` turn
	## when something arrives, for a step that waits for it.
	Out : { commands : List(U8), changed : U64, run : [Continue, Idle, Wake], on_arrival : Bool }

	## What the host gives the platform for one frame, encoded.
	Raw : { fixed : List(U8), events : List(U8), readbacks : List(U8), mail : List(U8) }

	## The size of the target surface in device pixels, and the pixels of one CSS pixel.
	Surface : { width : U32, height : U32, scale : F32 }

	## `frame`: the number of the frame; an arrival turn has the number of the last vsync turn.
	## `turn`: `Arrival(n)` is the n-th arrival turn since that vsync, from 1. `present_ns`:
	## the time the step draws for. `gap_ns`: the time since the last turn. `readbacks`: the answers of `read_buffer`. `mail`: the
	## answers of the services (`post`).
	Input : {
		frame : U64,
		turn : [Vsync, Arrival(U32)],
		now_ns : U64,
		present_ns : U64,
		gap_ns : U64,
		surface : Frame.Surface,
		controls : Controls,
		audio : Frame.AudioState,
		reports : List(Frame.Report),
		readbacks : Frame.Arrivals,
		mail : Frame.Arrivals,
	}

	## The audio of the host. `Off` when no `Audio.open!` succeeded, `Locked` until the player
	## presses something (a rule of browsers). `epoch` changes when the mixer lost its state or
	## commands, so the game must send its voices and buses again. `clock_ns` is the time of the
	## mixer, and `latency_ns` the time from there to the ear.
	AudioState : { status : [Off, Locked, Running], epoch : U32, clock_ns : U64, latency_ns : U32 }

	## What went wrong since the last frame. `CommandInvalid`: the index of the record in its
	## list (0xFFFFFFFF when the GPU library found it) and the text; nothing of that list ran.
	## `ServiceLost`: the port and the text. `ServiceBehind`: the port and the queued messages.
	## `FrameStats`, in a check host only: the Roc allocations and requested bytes of the last
	## turn's call (the list of reports is one of them), and whether its command list moved from
	## the one before. A list kept in the world and reset each frame does not move. `largest` is
	## the size of the largest allocation in bytes, and `cpu_ns` the time of the call.
	Report : [
		CommandInvalid(U32, Str),
		PassInvalid(Str),
		DeviceLost(Str),
		Unsupported(Str),
		ServiceLost(U32, Str),
		ServiceBehind(U32, U32),
		FrameStats({ allocs : U32, bytes : U32, commands_moved : Bool, largest : U32, cpu_ns : U64 }),
	]

	## One answer. `tag`: of the `read_buffer`, or the port of a service. `stamp`: the number
	## that the app gave the read or the post. `frame`: the frame whose list asked (0: a task).
	## `status`: 200 done, 3 not on this host, 9 the list did not run, 11 lost, 12 refused. The
	## `len` bytes of the answer start at byte `at` of the list (`u32_at`, `copy_into`).
	Arrival : { tag : U32, stamp : U64, frame : U64, status : U32, at : U64, len : U32 }

	## The answers of a frame or of `Gpu.submit!`, read in place: a contract word, then per
	## answer its length in words (8 header words included), tag, stamp, frame, status, byte
	## count and the bytes, padded to a word.
	Arrivals :: { bytes : List(U8) }.{

		from_bytes : List(U8) -> Frame.Arrivals
		from_bytes = |b| { bytes: b }

		## No answers. With `answer`, a CPU fake of a GPU handle makes the answers of a list.
		empty : {} -> Frame.Arrivals
		empty = |{}| { bytes: [1, 0, 0, 0] }

		## The answers and one more, done (status 200), of a task list (frame 0).
		answer : Frame.Arrivals, { tag : U32, stamp : U64, bytes : List(U8) } -> Frame.Arrivals
		answer = |arrivals, r| {
			len = r.bytes.len()
			header = [
				(8 + (len + 3) // 4).to_u32_wrap(),
				r.tag,
				r.stamp.to_u32_wrap(),
				r.stamp.shr_zf_wrap(32).to_u32_wrap(),
				0,
				0,
				200,
				len.to_u32_wrap(),
			]
			var $out = header.fold(
				arrivals.bytes,
				|b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [],
			).concat(r.bytes)
			while $out.len() % 4 != 0 {
				$out = $out.append(0)
			}
			{ bytes: $out }
		}

		## The bytes of the list of answers.
		bytes : Frame.Arrivals -> List(U8)
		bytes = |arrivals| arrivals.bytes

		## The answers in order. A broken record ends the fold.
		fold : Frame.Arrivals, a, (a, Frame.Arrival -> a) -> a
		fold = |arrivals, init, f| {
			b = arrivals.bytes
			var $acc = init
			var $at = 4.U64
			var $on = word(b, 0) == 1
			while $on and $at + 32 <= b.len() {
				size = 4 * word(b, $at).to_u64()
				len = word(b, $at + 28)
				if size < 32 or $at + size > b.len() or len.to_u64() > size - 32 {
					$on = Bool.False
				} else {
					$acc = f(
						$acc,
						{
							tag: word(b, $at + 4),
							stamp: wide(b, $at + 8),
							frame: wide(b, $at + 16),
							status: word(b, $at + 24),
							at: $at + 32,
							len,
						},
					)
					$at = $at + size
				}
			}
			$acc
		}

		## The texts that the page sent with `Frame.tell!`, in order.
		##
		## ```roc
		## w1 = input.mail.told(w, |old, text| if (text == "start") start(old) else old)
		## ```
		told : Frame.Arrivals, a, (a, Str -> a) -> a
		told = |arrivals, init, f| {
			# `f` is in the state: the compiler can copy `init` for a closure that holds a function.
			done = arrivals.fold(
				{ acc: init, f, from: arrivals.bytes },
				|s, r|
					if r.tag == page_port {
						{ acc: next, f: g, from } = s
						text = Str.from_utf8_lossy(from.sublist({ start: r.at, len: r.len.to_u64() }))
						{ acc: g(next, text), f: g, from }
					} else {
						s
					},
			)
			done.acc
		}

		## The word at byte `at`; 0 past the end.
		u32_at : Frame.Arrivals, U64 -> U32
		u32_at = |arrivals, at| word(arrivals.bytes, at)

		## The number with the bits of the word at byte `at`.
		f32_at : Frame.Arrivals, U64 -> F32
		f32_at = |arrivals, at| F32.from_bits(word(arrivals.bytes, at))

		## `out` with the `len` bytes from byte `at` at its end. Bytes past the end of the
		## answers are left out.
		append_to : Frame.Arrivals, U64, U32, List(U8) -> List(U8)
		append_to = |arrivals, at, len, out| out.concat(arrivals.bytes.sublist({ start: at, len: len.to_u64() }))

		## Copy `len` bytes from byte `at` into `into` at `to`, in place when `into` is unique.
		## Bytes past the end of either list are left out.
		copy_into : Frame.Arrivals, U64, U32, List(U8), U64 -> List(U8)
		copy_into = |arrivals, at, len, into, to| {
			from = arrivals.bytes
			size = into.len()
			n = len.to_u64().min(below(from.len(), at)).min(below(size, to))
			var $out = into
			# Blocks of 16 bytes; the last block ends at `n` and can overlap the one before.
			# Both lists hold `n` bytes from their start, so no access is out of bounds, and
			# `?? []` is never used (`?? $out` would copy the list at each block).
			if n >= 16 {
				var $i = 0.U64
				while $i + 16 < n {
					$out = U8x16.store(U8x16.load(from, at + $i) ?? U8x16.default(), $out, to + $i) ?? []
					$i = $i + 16
				}
				$out = U8x16.store(U8x16.load(from, at + n - 16) ?? U8x16.default(), $out, to + n - 16) ?? []
			} else {
				var $i = 0.U64
				while $i < n {
					$out = $out.set(to + $i, from.get(at + $i) ?? 0) ?? []
					$i = $i + 1
				}
			}
			$out
		}
	}

	## Send `text` to the frame loop, for a button of the page that changes the game. It arrives in
	## `mail` of the next turn, where `Arrivals.told` reads it, and an idle loop runs a turn for it. So
	## it is input as a key is: a `Tape` has it, and a replay needs no page. A text that is sent before
	## the first turn can be lost.
	##
	## A component has no `Ctx`. It counts what it asks for, and an effect sends it:
	## `<boink:effect do={|c| Frame.tell!(c, asked.text)} key={asked.n.to_str()} />`.
	tell! : c, Str => {} where [c.port_send! : c, Str, Str => {}]
	tell! = |ctx, text| ctx.port_send!("boink.tell", text)

	## A frame loop over the part `w` of the model.
	Loop(model) :: { spec : Frame.Spec, step : model, Frame.Input -> model, out : model -> Frame.Out }

	## The loop of the part that `lens` names: `step` changes it in place, `out` reads it.
	loop : Frame.Spec, Lens(model, w), (w, Frame.Input -> w), (w -> Frame.Out) -> Frame.Loop(model)
	loop = |spec, lens, step, out| {
		spec,
		step: |m, input| lens.modify(m, |w| step(w, input)),
		out: |m| out(lens.read(m)),
	}

	## For platforms: the declaration of a loop.
	spec_of : Frame.Loop(model) -> Frame.Spec
	spec_of = |game| game.spec

	## For platforms: one frame. The step, then `out` of the new model.
	run : Frame.Loop(model), model, Frame.Raw -> { model : model, out : Frame.Out }
	run = |game, model, raw| {
		next = (game.step)(model, decode(raw))
		{ out: (game.out)(next), model: next }
	}

	## For platforms: the output of an app with no `game`.
	idle : Frame.Out
	idle = { commands: [], changed: 0, run: Idle, on_arrival: Bool.False }

	## For platforms: the declaration of an app with no `game`.
	no_spec : Frame.Spec
	no_spec = { surface: "", at: "", labels: [], ui_every_ns: 0 }

	## For platforms and tests: the input of the step. `fixed` is words: contract 1, its length
	## in words, frame, `now_ns`, `present_ns`, `gap_ns` (two words each), width, height, the
	## bits of the scale, the turn (0 vsync, n the n-th arrival turn), then from byte 56 the
	## words of `Controls`. A missing word is 0. The whole layout:
	##
	## | Words | Bytes | Content |
	## | --- | --- | --- |
	## | 0, 1 | 0 to 7 | contract 1, length in words (37, or 200 with devices or audio) |
	## | 2 to 9 | 8 to 39 | frame, `now_ns`, `present_ns`, `gap_ns` (2 words each) |
	## | 10 to 13 | 40 to 55 | width, height, scale (F32), turn |
	## | 14 to 36 | 56 to 147 | words 0 to 22 of `Controls` |
	## | 37 to 182 | 148 to 731 | words 23 to 168 of `Controls` |
	## | 183 to 191 | 732 to 767 | 0 |
	## | 192, 193 | 768 to 775 | audio status (0 off, 1 locked, 2 running), audio epoch |
	## | 194 to 196 | 776 to 787 | `clock_ns` (2 words), `latency_ns` |
	## | 197 to 199 | 788 to 799 | 0 |
	##
	## Each report of `events` has a header word with the op in the low 16 bits and the length in
	## words in the high 16. Report 0x8008 (`FrameStats`) has 7 words: header, allocations, bytes,
	## moved (0 or 1), largest allocation, `cpu_ns` (2 words).
	decode : Frame.Raw -> Frame.Input
	decode = |raw| {
		f = raw.fixed
		{
			frame: wide(f, 8),
			turn: turn_of(word(f, 52)),
			now_ns: wide(f, 16),
			present_ns: wide(f, 24),
			gap_ns: wide(f, 32),
			surface: { width: word(f, 40), height: word(f, 44), scale: F32.from_bits(word(f, 48)) },
			controls: Controls.decode(f, 56),
			audio: audio_of(f),
			reports: reports_of(raw.events),
			readbacks: { bytes: raw.readbacks },
			mail: { bytes: raw.mail },
		}
	}

	## The fixed timestep, kept in the model. `acc_ns`: the time not yet simulated.
	## `last_ns`: the time of the last frame (0 before the first).
	Clock : { step_ns : U64, max_steps : U32, acc_ns : U64, last_ns : U64 }

	## A clock with a step of `step_ns` and at most `max_steps` steps in one frame.
	clock : U64, U32 -> Frame.Clock
	clock = |step_ns, max_steps| { step_ns, max_steps, acc_ns: 0, last_ns: 0 }

	## The number of fixed steps to run at `now_ns`, and `alpha` (0 to 1) between the last two
	## states for drawing. Whole steps above `max_steps` are dropped, so a long gap costs no
	## more than `max_steps`.
	advance : Frame.Clock, U64 -> { clock : Frame.Clock, steps : U32, alpha : F32 }
	advance = |c, now_ns| {
		gap = if (c.last_ns == 0) 0 else below(now_ns, c.last_ns)
		if c.step_ns == 0 {
			{ clock: { ..c, last_ns: now_ns }, steps: 0, alpha: 0 }
		} else {
			acc = c.acc_ns + gap
			rest = acc % c.step_ns
			steps = (acc // c.step_ns).min(c.max_steps.to_u64()).to_u32_wrap()
			{ clock: { ..c, acc_ns: rest, last_ns: now_ns }, steps, alpha: rest.to_f32() / c.step_ns.to_f32() }
		}
	}
}

# The `tag` of a text of the page in `mail`.
page_port : U32
page_port = 0x8000_0003

# `a - b`, or 0.
below : U64, U64 -> U64
below = |a, b| if (a > b) a - b else 0

# The little-endian word at byte `at`; 0 past the end.
word : List(U8), U64 -> U32
word = |b, at| U32.from_le_bytes(b, at) ?? 0

# Two words, the low word first.
wide : List(U8), U64 -> U64
wide = |b, at| word(b, at).to_u64() + word(b, at + 4).to_u64().shl_wrap(32)

# Words 192 to 196 of `fixed`.
audio_of : List(U8) -> Frame.AudioState
audio_of = |f| {
	status = match word(f, 768) {
		1 => Locked
		2 => Running
		_ => Off
	}
	{ status, epoch: word(f, 772), clock_ns: wide(f, 776), latency_ns: word(f, 784) }
}

# The turn word of `fixed`.
turn_of : U32 -> [Vsync, Arrival(U32)]
turn_of = |n| if (n == 0) Vsync else Arrival(n)

# The reports of `events`: a contract word, then records with a header of op (low 16 bits) and
# length in words (high 16 bits). Ops 0x8001 to 0x8008 are reports; a reader skips the others.
reports_of : List(U8) -> List(Frame.Report)
reports_of = |b| {
	var $out = []
	var $at = 4.U64
	var $on = word(b, 0) == 1
	while $on and $at + 4 <= b.len() {
		head = word(b, $at)
		size = 4 * (head // 65536).to_u64()
		if size == 0 or $at + size > b.len() {
			$on = Bool.False
		} else {
			record = b.sublist({ start: $at + 4, len: size - 4 })
			match head % 65536 {
				0x8001 => {
					$out = $out.append(CommandInvalid(word(record, 0), text_at(record, 4)))
				}
				0x8002 => {
					$out = $out.append(PassInvalid(text_at(record, 0)))
				}
				0x8004 => {
					$out = $out.append(DeviceLost(text_at(record, 0)))
				}
				0x8005 => {
					$out = $out.append(Unsupported(text_at(record, 0)))
				}
				0x8006 => {
					$out = $out.append(ServiceLost(word(record, 0), text_at(record, 4)))
				}
				0x8007 => {
					$out = $out.append(ServiceBehind(word(record, 0), word(record, 4)))
				}
				0x8008 => {
					$out = $out.append(FrameStats({ allocs: word(record, 0), bytes: word(record, 4), commands_moved: word(record, 8) != 0, largest: word(record, 12), cpu_ns: wide(record, 16) }))
				}
				_ => {}
			}
			$at = $at + size
		}
	}
	$out
}

# A byte count at `at`, then that many bytes of UTF-8 (cut at the end of the record).
text_at : List(U8), U64 -> Str
text_at = |record, at|
	Str.from_utf8_lossy(record.sublist({ start: at + 4, len: word(record, at).to_u64() }))

# ------------------------------------------------------------ tests

le : List(U32) -> List(U8)
le = |ws|
	ws.fold(
		[],
		|b, w|
			b.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()),
	)

# Two answers: 5 bytes, then a lost one with none.
two : List(U8)
two = le([1, 10, 5, 2, 1, 4, 3, 200, 5, 0x04030201, 0x3F800005, 8, 6, 8, 0, 9, 0, 11, 0])

answers : List(U8) -> List(Frame.Arrival)
answers = |b| Frame.Arrivals.from_bytes(b).fold([], |l, a| l.append(a))

expect answers(two) == [{ tag: 5, stamp: 0x1_0000_0002, frame: 0x3_0000_0004, status: 200, at: 36, len: 5 }, { tag: 6, stamp: 8, frame: 9, status: 11, at: 76, len: 0 }]

expect answers([]) == [] and answers(le([1])) == []

# Another contract, a short record, a length past the end, a byte count past the record.
expect answers(le([2, 8, 5, 0, 0, 0, 0, 200, 0])) == []

expect answers(le([1, 7, 5, 0, 0, 0, 0, 200, 0])) == []

expect answers(le([1, 9, 5, 0, 0, 0, 0, 200, 0])) == []

expect answers(le([1, 8, 5, 0, 0, 0, 0, 200, 1])) == []

expect answers(le([1, 9, 5, 0, 0, 0, 0, 200, 4, 7])).len() == 1

expect {
	a = Frame.Arrivals.from_bytes(two)
	a.u32_at(36) == 0x04030201 and a.f32_at(40).to_bits() == 0x3F800005 and a.u32_at(1000) == 0
}

expect Frame.Arrivals.from_bytes(two).copy_into(36, 3, [9, 9, 9, 9, 9], 1) == [9, 1, 2, 3, 9]

# Cut at the end of the target, and at the end of the source.
expect Frame.Arrivals.from_bytes(two).copy_into(36, 4, [9, 9, 9], 2) == [9, 9, 1]

expect Frame.Arrivals.from_bytes([1, 2]).copy_into(1, 4, [9, 9, 9], 0) == [2, 9, 9]

expect Frame.Arrivals.from_bytes([1, 2]).copy_into(5, 4, [9], 7) == [9]

# A normal copy from the start of the answers.
expect Frame.Arrivals.from_bytes([1, 2]).copy_into(0, 2, [9, 9, 9], 1) == [9, 1, 2]

# The byte loop, one block, and blocks with an overlapping last one: each length to 70.
counting : U64 -> List(U8)
counting = |n| {
	var $out = []
	var $i = 0.U64
	while $i < n {
		$out = $out.append(($i % 251).to_u8_wrap())
		$i = $i + 1
	}
	$out
}

copies_like_a_byte_loop : U64 -> Bool
copies_like_a_byte_loop = |n| {
	from = counting(100)
	out = Frame.Arrivals.from_bytes(from).copy_into(3, n.to_u32_wrap(), List.repeat(255, 90), 7)
	out
		== List.repeat(255, 7)
			.concat(from.sublist({ start: 3, len: n }))
			.concat(List.repeat(255, 83 - n))
}

expect {
	var $ok = Bool.True
	var $n = 0.U64
	while $n <= 70 {
		$ok = $ok and copies_like_a_byte_loop($n)
		$n = $n + 1
	}
	$ok
}

# A large copy, cut at the end of the target.
expect {
	from = counting(1_000_000)
	out = Frame.Arrivals.from_bytes(from).copy_into(1, 1_000_000, List.repeat(0, 800_000), 5)
	out.len() == 800_000 and out == List.repeat(0, 5).concat(from.sublist({ start: 1, len: 799_995 }))
}

# The answer words of an answer with the largest values.
expect {
	a = Frame.Arrivals.empty({}).answer({ tag: 0xFFFFFFFF, stamp: 0xFFFFFFFFFFFFFFFF, bytes: [7] })
	a.bytes() == le([1, 9, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0, 0, 200, 1, 7])
}

sample : Frame.Raw
sample = {
	fixed: le([1, 14, 2, 1, 4, 3, 6, 5, 8, 7, 640, 480, 0x40000000, 3]),
	events: le([
		1,
		0x0005_8001,
		3,
		5,
		0x64616572,
		0x21,
		0x0002_0001,
		99,
		0x0003_8002,
		2,
		0x6F6E,
		0x0002_8003,
		7,
		0x0003_8004,
		1,
		0x61,
		0x0003_8005,
		1,
		0x62,
		0x0004_8006,
		2,
		1,
		0x63,
		0x0003_8007,
		2,
		9,
		0x0007_8008,
		3,
		40,
		1,
		24,
		9,
		1,
	]),
	readbacks: two,
	mail: [],
}

expect {
	i = Frame.decode(sample)
	i.frame == 0x1_0000_0002 and i.now_ns == 0x3_0000_0004 and i.present_ns == 0x5_0000_0006 and i.gap_ns == 0x7_0000_0008 and i.surface.width == 640 and i.surface.height == 480 and i.surface.scale.to_bits() == 0x40000000
}

expect Frame.decode(sample).turn == Arrival(3)

# The controls start at byte 56; a host that sends 14 words has none.
expect !Frame.decode(sample).controls.key_down(KeyA) and Frame.decode({ ..sample, fixed: sample.fixed.concat(le([1])) }).controls.key_down(KeyA)

# No turn word, and the word 0: a vsync turn.
expect Frame.decode({ ..sample, fixed: [] }).turn == Vsync and Frame.decode({ ..sample, fixed: le([1, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]) }).turn == Vsync

expect Frame.decode({ ..sample, fixed: le([1, 14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]) }).turn == Arrival(1)

expect Frame.decode(sample).reports == [CommandInvalid(3, "read!"), PassInvalid("no"), DeviceLost("a"), Unsupported("b"), ServiceLost(2, "c"), ServiceBehind(2, 9), FrameStats({ allocs: 3, bytes: 40, commands_moved: Bool.True, largest: 24, cpu_ns: 0x1_0000_0009 })]

# A host without the two last fields sends 4 words.
expect reports_of(le([1, 0x0004_8008, 3, 40, 0])) == [FrameStats({ allocs: 3, bytes: 40, commands_moved: Bool.False, largest: 0, cpu_ns: 0 })]

# A block of 200 words with these words from word 192.
audio_words : List(U32) -> Frame.AudioState
audio_words = |ws| Frame.decode({ fixed: le(List.repeat(0, 192).concat(ws)), events: [], readbacks: [], mail: [] }).audio

expect audio_words([2, 7, 5, 1, 9]) == { status: Running, epoch: 7, clock_ns: 0x1_0000_0005, latency_ns: 9 }

expect audio_words([1, 0, 0, 0, 0]).status == Locked

expect audio_words([3, 0, 0, 0, 0]).status == Off

# A block of 37 words has no audio.
expect Frame.decode(sample).audio == { status: Off, epoch: 0, clock_ns: 0, latency_ns: 0 }

expect Frame.Arrivals.from_bytes([1, 2, 3, 4, 5]).append_to(1, 3, [9]) == [9, 2, 3, 4]

expect Frame.Arrivals.from_bytes([1, 2, 3]).append_to(2, 8, []) == [3] and Frame.Arrivals.from_bytes([1, 2, 3]).append_to(5, 1, [9]) == [9]

expect Frame.decode(sample).readbacks.fold(0, |n, _| n + 1) == 2 and Frame.decode(sample).mail.fold(0, |n, _| n + 1) == 0

# A record of length 0 and a length past the end stop the reader.
expect reports_of(le([1, 0x0000_8003, 7])) == [] and reports_of(le([1, 0x0009_8003, 7])) == [] and reports_of([]) == []

expect reports_of(le([2, 0x0002_8003, 7])) == [] and reports_of(le([2, 0x0004_8008, 3, 40, 0])) == []

Model : { menu : U64, game : { frames : U64, width : U32 } }

test_loop : Frame.Loop(Model)
test_loop = Frame.loop(
	{ surface: "s", at: "game", labels: ["frames"], ui_every_ns: 5 },
	Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
	|w, i| { frames: w.frames + i.frame, width: i.surface.width },
	|w| { commands: [w.frames.to_u8_wrap()], changed: w.width.to_u64(), run: Continue, on_arrival: w.width == 640 },
)

expect {
	r = Frame.run(test_loop, { menu: 3, game: { frames: 1, width: 0 } }, sample)
	r.model == { menu: 3, game: { frames: 0x1_0000_0003, width: 640 } } and r.out == { commands: [3], changed: 640, run: Continue, on_arrival: Bool.True }
}

expect Frame.spec_of(test_loop) == { surface: "s", at: "game", labels: ["frames"], ui_every_ns: 5 }

expect Frame.idle == { commands: [], changed: 0, run: Idle, on_arrival: Bool.False }

# The clock: no step at the first frame, whole steps and the rest, the cap, a time that goes back.
ticks : List(U64) -> List((U32, U64, U32))
ticks = |times| {
	var $c = Frame.clock(100, 3)
	var $out = []
	for t in times {
		r = Frame.advance($c, t)
		$c = r.clock
		$out = $out.append((r.steps, r.clock.acc_ns, r.alpha.to_bits()))
	}
	$out
}

# alpha 0.5 is 0x3F000000, 0.25 0x3E800000, 0.75 0x3F400000.
expect ticks([1000, 1250, 1275, 1300]) == [(0, 0, 0), (2, 50, 0x3F000000), (0, 75, 0x3F400000), (1, 0, 0)]

expect ticks([1000, 2025, 2100, 50, 150]) == [(0, 0, 0), (3, 25, 0x3E800000), (1, 0, 0), (0, 0, 0), (1, 0, 0)]

expect {
	r = Frame.advance(Frame.clock(0, 3), 10)
	r.steps == 0 and r.clock.last_ns == 10
}

# The answers that a fake makes, read back: tag, stamp, frame, status and the bytes.
read_back : Frame.Arrivals -> List((U32, U64, U64, U32, List(U8)))
read_back = |all|
	all.fold(
		[],
		|acc, a| acc.append((a.tag, a.stamp, a.frame, a.status, all.copy_into(a.at, a.len, List.repeat(0, a.len.to_u64()), 0))),
	)

expect read_back(Frame.Arrivals.empty({})) == []

expect read_back(Frame.Arrivals.empty({}).answer({ tag: 5, stamp: 0x1_0000_0002, bytes: [1, 2, 3, 4, 5] }).answer({ tag: 6, stamp: 7, bytes: [] })) == [(5, 0x1_0000_0002, 0, 200, [1, 2, 3, 4, 5]), (6, 7, 0, 200, [])]

expect Frame.Arrivals.empty({}).answer({ tag: 0, stamp: 0, bytes: [1] }).bytes().len() == 4 + 32 + 4

# Two texts of the page around the answer of a service.
expect {
	mail = Frame.Arrivals.empty({}).answer({ tag: page_port, stamp: 0, bytes: "start".to_utf8() }).answer({ tag: 5, stamp: 0, bytes: "no".to_utf8() }).answer({ tag: page_port, stamp: 0, bytes: [] })
	mail.told(["first"], |l, text| l.append(text)) == ["first", "start", ""] and Frame.Arrivals.empty({}).told(1, |_, _| 2) == 1
}
