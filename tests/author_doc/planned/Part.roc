import rb.Game
import scene.Ref

Part(s) :: { name : Str, line : U32, joints : List(s -> F32), parts : List(Part(s)) }.{
	box : F32, F32, F32 -> Part(s)
	box = |_, _, _| { name: "", line: 0, joints: [], parts: [] }

	on : Part(s), F32, F32, F32 -> Part(s)
	on = |p, _, _, _| p

	centre : Part(s), F32, F32, F32 -> Part(s)
	centre = |p, _, _, _| p

	hinge : Part(s), [X, Y, Z], Game.Lens(s, F32, {}, F32) -> Part(s)
	hinge = |p, _, lens| { ..p, joints: p.joints.append(|s| lens(s, {}, |a, _| (a, a)).1) }

	slide : Part(s), [X, Y, Z], Game.Lens(s, F32, {}, F32) -> Part(s)
	slide = |p, axis, lens| p.hinge(axis, lens)

	limits : Part(s), F32, F32 -> Part(s)
	limits = |p, _, _| p

	named : Part(s), Ref -> Part(s)
	named = |p, r| { ..p, name: r.text() }

	own : Part(s), U32, c -> Part(s) where [c.to_part_part : c -> [PartPart(Part(s))]]
	own = |p, line, c| match c.to_part_part() {
		PartPart(q) => { ..p, parts: p.parts.append(q.on_line(line)) }
	}

	on_line : Part(s), U32 -> Part(s)
	on_line = |p, line| { ..p, line }

	to_part_part : Part(s) -> [PartPart(Part(s))]
	to_part_part = |p| PartPart(p)

	to_rig_part : Part(s) -> [PartPart(Part(s))]
	to_rig_part = |p| PartPart(p)

	## The names from the outside in, each with the owner before it, its line and its joint values.
	told : Part(s), Str, s -> List((Str, U32, List(F32)))
	told = |p, owner, s| p.parts.fold(
		[("${owner}/${p.name}", p.line, p.joints.map(|f| f(s)))],
		|l, q| l.concat(q.told(p.name, s)),
	)
}
