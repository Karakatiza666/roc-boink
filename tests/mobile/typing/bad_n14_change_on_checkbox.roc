# expect: accepts_choose | Mobile.Checkbox
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.checkbox([Mobile.on_change(|_, m| m)])
}
