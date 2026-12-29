import core.Encoder
import core.Frame

# The step of the tape spec app (tests/spec/specs/tape.scm): a point that the keys and the
# pointer move, with float math that must give the same bits on every host. Each turn posts its
# state to a port that no host has, so the command list, and its hash in a tape, follow the state.
# tests/spec/tape.roc runs it in a browser, tests/spec/tape_replay.roc in a native program.
TapeStep :: [].{
	World : { x : F32, y : F32, speed : F32, taps : U32, turns : U32, list : Encoder }

	init : World
	init = { x: 0, y: 0, speed: 1, taps: 0, turns: 0, list: Encoder.new({}) }

	step : World, Frame.Input -> World
	step = |w, input| {
		c = input.controls
		dt = input.gap_ns.to_f32() / 1_000_000_000
		p = c.pointer()
		push = if (c.key_down(KeyD)) 40 else if (c.key_down(KeyA)) -40 else 0
		told = input.mail.told(w.speed, |old, text| if (text == "boost") old + 5 else old)
		speed = (told * 0.99 + (push * dt + p.x / 3000) / (1 + p.y / 700)).abs().sqrt()
		x = w.x + speed * dt * 7
		y = (w.y * w.y + speed / 3).sqrt()
		taps = if (c.key_pressed(Space)) w.taps + 1 else w.taps
		turns = w.turns + 1
		bytes = [x.to_bits(), y.to_bits(), speed.to_bits(), taps, turns, input.surface.width].fold(
			[],
			|b, v| v.to_u64().append_le_bytes_to(b, 4) ?? [],
		)
		{ x, y, speed, taps, turns, list: w.list.reset().post(0x80000007, input.frame, bytes) }
	}

	out : World -> Frame.Out
	out = |w| { commands: w.list.bytes(), changed: 0, run: Continue, on_arrival: Bool.False }
}
