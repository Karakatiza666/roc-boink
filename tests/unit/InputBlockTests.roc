import "input_block.txt" as table : Str
import core.Controls
import core.Frame

## The shared input block `input_block.txt`: the core reads its words as its `read` lines say.
InputBlockTests :: [].{}

rows : List(List(Str))
rows = table.split_on("\n").map(|line| line.split_on("\t"))

# The 200 words as the bytes of `Frame.Raw.fixed`.
fixed : List(U8)
fixed = {
	words = rows.fold(
		List.repeat(0.U32, 200),
		|ws, row|
			match row {
				["word", index, value, _] => ws.set(U64.from_str(index) ?? 999, hex(value)) ?? []
				_ => ws
			},
	)
	words.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])
}

hex : Str -> U32
hex = |s|
	s.to_utf8().drop_first(2).fold(
		0.U32,
		|n, d| n * 16 + (if (d >= 65) d - 55 else d - 48).to_u32(),
	)

i : Frame.Input
i = Frame.decode({ fixed, events: [], readbacks: [], mail: [] })

flags : List((Bool, Str)) -> Str
flags = |all| {
	set = all.keep_if(|(on, _)| on).map(|(_, name)| name)
	if (set == []) "-" else Str.join_with(set, " ")
}

key : Controls.Key -> Str
key = |k| flags([(i.controls.key_down(k), "down"), (i.controls.key_pressed(k), "pressed"), (i.controls.key_released(k), "released")])

button : Controls.Button -> Str
button = |b| flags([(i.controls.button_down(b), "down"), (i.controls.button_pressed(b), "pressed"), (i.controls.button_released(b), "released")])

pad : U64 -> Str
pad = |n| {
	p = i.controls.pad(n)
	if p.connected {
		"${Str.inspect(p.family)} generation ${p.generation.to_str()}${if (p.rumble) " rumble" else ""}"
	} else {
		"none"
	}
}

numbers : List(F32) -> Str
numbers = |ns| Str.join_with(ns.map(|n| Str.inspect(n)), " ")

touches : List(List(Str))
touches = i.controls.fold_touches(
	[],
	|all, t|
		all.append([
			"touch ${t.id.to_str()}",
			"${flags([(t.began, "began"), (t.ended, "ended"), (t.canceled, "canceled")])} ${numbers([t.x, t.y, t.dx, t.dy, t.start_x, t.start_y])} ${t.age_ms.to_str()}",
		]),
)

got : List(List(Str))
got = {
	c = i.controls
	p = c.pointer()
	m = c.mouse_delta()
	w = c.wheel()
	a = i.audio
	[
		["frame", "${i.frame.to_str()} now ${i.now_ns.to_str()} present ${i.present_ns.to_str()} gap ${i.gap_ns.to_str()} turn ${if (i.turn == Vsync) "vsync" else "arrival"}"],
		["surface", "${i.surface.width.to_str()} ${i.surface.height.to_str()} ${Str.inspect(i.surface.scale)}"],
		["key KeyW", key(KeyW)],
		["key KeyE", key(KeyE)],
		["key F13", key(F13)],
		["key KeyA", key(KeyA)],
		["button Primary", button(Primary)],
		["button Forward", button(Forward)],
		["button Secondary", button(Secondary)],
		["button Back", button(Back)],
		["pointer", numbers([p.x, p.y])],
		["mouse_delta", numbers([m.dx, m.dy])],
		["locked focused", "${if (c.pointer_locked()) "yes" else "no"} ${if (c.focused()) "yes" else "no"}"],
		["wheel", numbers([w.dx, w.dy, w.zoom])],
		["pad 0", pad(0)],
		["pad 1", pad(1)],
		["pad 2", pad(2)],
	]
		.concat(touches)
		.append(["audio", "${Str.inspect(a.status)} epoch ${a.epoch.to_str()} clock ${a.clock_ns.to_str()} latency ${a.latency_ns.to_str()}"])
}

want : List(List(Str))
want = rows.keep_oks(
	|row|
		match row {
			["read", name, value] => Ok([name, value])
			_ => Err(NoRow)
		},
)

expect fixed.len() == 800
expect want.len() == 21
expect got == want
