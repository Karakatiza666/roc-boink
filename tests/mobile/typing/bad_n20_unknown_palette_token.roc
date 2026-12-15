# expect: Mobile.Palette
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.column([Mobile.palette({ primary: Set(Same(0x1)), label: Inherit })], [])
}
