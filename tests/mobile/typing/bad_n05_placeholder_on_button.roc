# expect: accepts_field | Mobile.Button
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.button([Mobile.placeholder("x")], [])
}
