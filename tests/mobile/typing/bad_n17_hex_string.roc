# expect: string literal | U32
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.text([Mobile.color(Hex("#ff0000"))], [])
}
