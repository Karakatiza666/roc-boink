# expect: accepts_check | Mobile.TextField
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.text_field([Mobile.checked_of(|_| Bool.True)])
}
