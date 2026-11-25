import Anim
import Css
spin : {} -> Anim(Css)
spin = |{}| Anim.make("keyframes frames=0%{transform:rotate(-1turn)}")
main! = |_| {
	echo!(Css.intro(Css.fade({}).global()))
	echo!(Css.intro(spin({})))
	Ok({})
}
