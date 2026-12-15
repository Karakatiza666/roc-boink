# expect: type mismatch | Mobile.HorizontalAlign
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.column([Mobile.align_x(Top)], [])
}
