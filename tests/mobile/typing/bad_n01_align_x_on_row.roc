# expect: accepts_align_x | Mobile.Row
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.row([Mobile.align_x(Center)], [])
}
