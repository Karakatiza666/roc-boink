import core.Frame
import input.Actions
import input.Bindings
import net.Room
import rb.Game
import rocco.Kit
import rocco.RoccoNet
import stage.Stage
import Fake

## The tests of the field `net` of `Kit` with no host.
Nets :: [].{}

Act := [Move].{
	index : Act -> U64
	index = |_| 0
}

# `wants`: what the frame asks of the clock. `says`: whether the room has something to send. `texts`: what
# `told` of the spec got.
W : { room : Room, wants : RoccoNet.Drive, says : Bool, texts : List(Str), steps : U64 }

NetKit : Kit(W, Act, {}, {})

line : RoccoNet.Line(W)
line = { room: |w| w.room, over_room: |w, f| { ..w, room: f(w.room) }, frame: |w, _| (w, w.wants) }

alone : Kit.Spec(W, Act, {}, {})
alone = {
	canvas: "board",
	picture: Stage.flat,
	keys: Bindings.new([("move", Move)], []),
	game: {
		step_ns: 16666667,
		max_steps: 100,
		events: 0,
		cues: { room: 0, window: 0 },
		stores: [],
		phases: [Game.run("count", |g, _| g.edit(|w| { ..w, steps: w.steps + 1 }))],
		huds: [],
		merge: Actions.merge,
	},
	start: |_| world,
	show: |_, s| s,
	told: |k, text| { ..k, game: { ..k.game, user: { ..k.game.user, texts: k.game.user.texts.append(text) } } },
}

spec : Kit.Spec(W, Act, {}, {})
spec = { ..alone, net: { ..RoccoNet.part(line), asks: |_, w| w.says } }

world : W
world = { room: Room.new({ rules: 1 }).enter({ room: "a", how: Join }, { name: "me", ready: False, pick: 0 }), wants: Speed(100), says: False, texts: [], steps: 0 }

# Turn `n` of 60 in a second, with texts of the page.
turn : U64, List(Str) -> Frame.Input
turn = |n, texts| {
	mail = texts.fold(Frame.Arrivals.empty({}), |m, text| m.answer({ tag: 0x8000_0003, stamp: 0, bytes: text.to_utf8() })).bytes()
	Frame.decode({ fixed: Fake.fixed({ now_ns: 1000000000 + n * 16666667, held: False, arrival: 0 }), events: [], readbacks: [], mail })
}

run : Kit.Spec(W, Act, {}, {}), NetKit, U64, U64 -> NetKit
run = |s, k, first, end| if (first < end) run(s, Kit.turn(s, k, turn(first, [])), first + 1, end) else k

view_bit : NetKit -> Bool
view_bit = |k| Kit.out(k).changed.shr_zf_wrap(63) == 1

steps : W, U64 -> U64
steps = |w, turns| run(spec, Kit.turn(spec, Fake.ready(spec, w), turn(0, [])), 1, turns + 1).world().steps

# The match drives the clock: 60 frames at full speed, at 300 %, in a pause, and in a jump.
expect steps(world, 60) >= 59 and steps(world, 60) <= 61

expect steps({ ..world, wants: Speed(300) }, 60) >= 177 and steps({ ..world, wants: Speed(300) }, 60) <= 181

expect steps({ ..world, wants: Speed(0) }, 60) == 0

expect steps({ ..world, wants: Skip(40) }, 60) >= 40 * 60

# `Kit.mode(Paused)` stops this machine, whatever the match says.
expect run(spec, Kit.mode(Fake.ready(spec, world), Paused), 0, 60).world().steps == 0

# A game with no `net` has the clock of its own.
expect run(alone, Fake.ready(alone, { ..world, wants: Speed(0) }), 0, 60).world().steps > 50

# The texts of the line go to the room, and all others to `told`. Only those of the game make the page
# again by themselves.
expect {
	k = Kit.turn(spec, Fake.ready(spec, world), turn(0, [RoccoNet.write([200]), "play", "boink.net:g"]))
	k.world().texts == ["play"] and k.world().room.stage() == Over(LineLost)
}

expect {
	quiet = run(spec, Fake.ready(spec, world), 0, 3)
	!(view_bit(quiet))
		and !(view_bit(Kit.turn(spec, quiet, turn(3, [RoccoNet.write([200])]))))
		and view_bit(Kit.turn(spec, quiet, turn(3, ["play"])))
}

# With no `net`, such a text is one as any other.
expect Kit.turn(alone, Fake.ready(alone, world), turn(0, ["boink.net:g"])).world().texts == ["boink.net:g"]

# When the room has something to say, or its line ended, the task that waits for it runs now.
expect {
	quiet = run(spec, Fake.ready(spec, world), 0, 3)
	says = Kit.turn(spec, Fake.ready(spec, { ..world, says: True }), turn(0, []))
	lost = Kit.turn(spec, quiet, turn(3, ["boink.net:l"]))
	Kit.out(quiet).run == Continue and Kit.out(says).run == Wake and view_bit(says) and Kit.out(lost).run == Wake and Kit.out(Kit.idle(says, turn(1, []))).run != Wake
}
