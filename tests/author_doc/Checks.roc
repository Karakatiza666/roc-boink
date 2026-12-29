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

# The rig: owners, lines, and a joint value from each lens.
expect Crane.crane.told({ slew: 1, arm: { luff: 2, reach: 3 } }) == [
	("/base", 11, []),
	("base/mast", 13, [1]),
	("mast/boom", 14, [2]),
	("boom/trolley", 19, [3]),
	("boom/lamp#0", 21, []),
	("boom/lamp#1", 21, []),
	("mast/cab", 22, []),
]

expect Crane.crane.ropes() == ["trolley-mast"]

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
