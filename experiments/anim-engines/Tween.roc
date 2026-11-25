import Anim
Tween := [Tween].{
	alpha : {} -> Anim(Tween)
	alpha = |{}| Anim.make("tween frames=0%{alpha:0}")

	intro : Anim(Tween) -> Str
	intro = |a| "in=${a.text()}"
}
