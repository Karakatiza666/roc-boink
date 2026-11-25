import Anim
import Css
import Tween
main! = |_| {
	echo!(Tween.intro(Css.fade({}).global()))
	Ok({})
}
