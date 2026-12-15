# expect: accepts_press | Mobile.Text
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.text([Mobile.on_click(|m| m)], [])
}
