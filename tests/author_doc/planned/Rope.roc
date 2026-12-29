import scene.Ref

Rope :: { a : Ref, b : Ref, length : F32 }.{
	between : Ref, Ref, F32 -> Rope
	between = |a, b, length| { a, b, length }

	to_rig_part : Rope -> [RopePart(Rope)]
	to_rig_part = |r| RopePart(r)

	text : Rope -> Str
	text = |r| "${r.a.text()}-${r.b.text()}"
}
