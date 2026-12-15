# expect: accepts_submit | Mobile.Column
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.column([Mobile.on_submit(|m| m)], [])
}
