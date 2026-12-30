import Arena
import cpu.Inline
import hunt.Hunt3
import phys.Phys
import phys.Sim

## Arena.rocl against the arena of examples/prophunt3d in rocconstein.
Same :: [].{}

of_level : List(Phys.Spec)
of_level = Arena.built.rows().map_with_index(|_, i| Arena.built.spec(i))

expect of_level == Hunt3.specs

# The state hashes of 60 steps, in which the props come to rest.
hashes : List(Phys.Spec) -> List(U64)
hashes = |specs| {
	config : Phys.Config
	config = { ..Phys.config(64), keep: 4, hash_every: 1, out: { poses: All, velocities: True } }
	start = Sim.start(config, Inline.new([])) ?? crash "no world"
	var $sim = specs.fold(start, |sim, spec| sim.add(spec).0)
	var $out = []
	for _ in 1.U64..=60 {
		(sealed, _) = $sim.gate().0.seal({})
		$sim = sealed.take({})
		$out = $out.append($sim.hash($sim.view_step()) ?? 0)
	}
	$out
}

expect {
	found = hashes(of_level)
	found.last() != Ok(0) and found == hashes(Hunt3.specs)
}
