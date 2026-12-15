# expect: accepts_edit | Mobile.Checkbox
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.checkbox([Mobile.value_of(|m| m.s)])
}
