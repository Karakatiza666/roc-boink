# expect: accepts_range | Mobile.Switch
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.switch([Mobile.step(1)])
}
