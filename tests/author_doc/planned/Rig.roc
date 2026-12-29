import Part
import Rope

Rig(s) :: { parts : List(Part(s)), ropes : List(Rope) }.{
	new : {} -> Rig(s)
	new = |_| { parts: [], ropes: [] }

	own : Rig(s), U32, c -> Rig(s) where [c.to_rig_part : c -> [PartPart(Part(s)), RopePart(Rope)]]
	own = |rig, line, c| match c.to_rig_part() {
		PartPart(p) => { ..rig, parts: rig.parts.append(p.on_line(line)) }
		RopePart(r) => { ..rig, ropes: rig.ropes.append(r) }
	}

	told : Rig(s), s -> List((Str, U32, List(F32)))
	told = |rig, s| rig.parts.fold([], |l, p| l.concat(p.told("", s)))

	ropes : Rig(s) -> List(Str)
	ropes = |rig| rig.ropes.map(Rope.text)
}
