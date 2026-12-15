# expect: accepts_check | Mobile.Choice
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.picker(["A"], [Mobile.on_toggle(|_, m| m)])
}
