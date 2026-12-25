import core.Frame
import input.Actions
import input.Mapper
import input.Source

## The keys and the pointer of a frame through the actions of `input`. `core.Controls` has the
## methods that `Mapper.eval` asks for, so this module only names the fields of `Frame.Input`.
##
## ```roc
## input = RoccoInput.eval(mapper, contexts, frame)
## g = Game.step(spec, game, { now_ns: frame.now_ns, first: input.first, later: input.later })
## ```
RoccoInput :: [].{

	## `Mapper.eval` of the controls and the time of the frame.
	eval : Mapper(a), List(Source.Context(a)), Frame.Input -> { mapper : Mapper(a), first : Actions(a), later : Actions(a) }
		where [a.index : a -> U64]
	eval = |mapper, contexts, frame| Mapper.eval(mapper, contexts, frame.controls, frame.now_ns)
}

Act := [Jump].{
	index : Act -> U64
	index = |_| 0
}

jump : List(Source.Context(Act))
jump = [{ name: "play", priority: 0, on: Bool.True, bindings: [Source.bind(Jump, Key(Space), Pressed)] }]

le : List(U32) -> List(U8)
le = |ws|
	ws.fold(
		[],
		|b, w|
			b.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()),
	)

# A frame at 7 ns with these words of `Controls.decode` (the down keys first).
frame_of : List(U32) -> Frame.Input
frame_of = |controls| Frame.decode({ fixed: le([1, 14, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0].concat(controls)), events: [], readbacks: [], mail: [] })

# Space is key 58 of the host's order: bit 26 of the second word. Down (8 words), then pressed.
space : List(U32)
space = [0, 0x04000000, 0, 0, 0, 0, 0, 0, 0, 0x04000000]

expect RoccoInput.eval(Mapper.new({}), jump, frame_of(space)).first.pressed(Jump)

expect !RoccoInput.eval(Mapper.new({}), jump, frame_of([])).first.pressed(Jump)

# The time of the frame reaches the mapper: the key was held from 7 ns.
expect RoccoInput.eval(Mapper.new({}), jump, frame_of(space)).mapper.held_ns(Jump, 10) == 3
