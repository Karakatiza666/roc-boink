import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	slide_to : MobileAnim
	slide_to = MobileAnim.flip({ duration: 250, delay: 20, easing: EaseInOut })

	view : View({ n : I64, s : Str })
	view = Mobile.row([Mobile.Prop.one(MobileAnim.animate(slide_to))], [])
}
