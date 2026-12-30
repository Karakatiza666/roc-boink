import Buses
import Crane
import Keys
import Patrol
import Rules
import Yard
import cpu.Inline
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import scene.Do
import scene.Ref
import scene.Rig
import sound.Sound

# What the examples of the author document mean, beside that they compile.
Checks :: [].{}

# The levels: 16 things, the line of an item, the names of a loop, the correction by `edit`.
expect Yard.built.len() == 16

expect Yard.built.rows().map(|row| row.line) == [16, 17, 18, 19, 20, 27, 11, 28, 11, 31, 33, 31, 31, 33, 31, 34]

expect {
	third = Yard.built.pose(Yard.names.post.nth(2))
	(third.x, third.z) == (2, 3)
}

expect {
	lamps = Yard.built.rows().keep_if(|row| row.name == "lamp").map(|row| (row.at.x, row.at.y))
	lamps == [(6, 4), (-6, 3.5)]
}

expect match Yard.built.rows().last() {
	Ok({ kind: Kind(Guard({ from, to })), .. }) => from.row() == Row(9) and to.row() == Row(6)
	_ => False
}

# The behaviour starts, and its actions are places.
expect {
	(walked, _, _) = Rules.patrol.run(Rules.patrol.start(), { dt: 0.5, facts: {} }, [], {}, |l, o, job, _| (l.append(job), o, Busy))
	match walked {
		[Walk(at)] => at.x == -6 and at.z == 3
		_ => False
	}
}

# The input map.
expect Keys.play.bindings.len() == 3 and Keys.menu.modal

# The number of a bus is its place in the tree.
expect Sound.number(Buses.rain.to) == 3

# The rig as rows: owners, lines and keys. The two lamps of the loop have names of their own.
crane : Rig.Built(Crane.State)
crane = Crane.crane.build()

expect crane.rows().map(|row| (row.key, row.owner, row.line)) == [
	("base", Rig, 11),
	("mast", Row(0), 13),
	("boom", Row(1), 14),
	("trolley", Row(2), 19),
	("lamp#0", Row(2), 21),
	("lamp#1", Row(2), 21),
	("cab", Row(1), 22),
]

# Each lens moves its part: the mast turns +z to +x, and the trolley is 3 m from the mast.
# Then the state with the values of the joints comes back.
expect {
	state = { slew: 1.5707964, arm: { luff: 0, reach: 3 } }
	m = crane.start(Phys.identity, state)
	at = crane.pose(m, Crane.names.trolley)
	(at.x - 3).abs() < 0.001 and (at.y - 6).abs() < 0.001 and at.z.abs() < 0.001 and crane.reached(m, { slew: 0, arm: { luff: 0, reach: 0 } }) == state
}

# 7 parts, and a rope of 8 pieces that hangs, because its ends are nearer than 9 m.
expect {
	m = crane.start(Phys.identity, { slew: 0, arm: { luff: 0, reach: 3 } })
	crane.scenery(m, 1, 0, |n, _, _| n + 1) == 15
}

# The form that `RoccoFrame.lens` takes: a value to the lens, and one back.
expect {
	state = { slew: 1, arm: { luff: 2, reach: 3 } }
	(changed, old) = Crane.at_arm_reach(state, 1, |x, more| (x + more, x))
	old == 3 and changed == { slew: 1, arm: { luff: 2, reach: 4 } }
}

# The phase that reads the level: two steps take 16 things, and one of them is a crate.
expect {
	world : Rules.W
	world = { sim: Sim.start(Phys.config(32), Inline.new([])) ?? crash "no world", crates: Store.with_capacity3(4), row: 0 }
	spec : Game.Spec(Rules.W, {}, {}, {}, {})
	spec = { step_ns: 16666667, max_steps: 1, events: 1, cues: { room: 1, window: 0 }, stores: [Game.store3("crates", Rules.crates)], phases: [Game.run("enter", Rules.enter)], huds: [], merge: |a, _| a }
	(one, _) = Game.one(spec, Game.start(spec, world), {}, {})
	(two, _) = Game.one(spec, one, {}, {})
	one.user.row == 8 and two.user.row == 16 and two.user.crates.len() == 1
}
