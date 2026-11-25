import Anim
Css := [Css].{
	fade : {} -> Anim(Css)
	fade = |{}| Anim.make("keyframes frames=0%{opacity:0}")

	intro : Anim(Css) -> Str
	intro = |a| "in=${a.text()}"
}
