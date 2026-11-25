## Phantom engine parameter probe.
Anim(e) :: { spec : Str }.{
	global : Anim(e) -> Anim(e)
	global = |a| { spec: "${a.spec} global" }

	make : Str -> Anim(e)
	make = |s| { spec: s }

	text : Anim(e) -> Str
	text = |a| a.spec
}
