# expect: ios
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.text([Mobile.Prop.one(MobileAnim.intro(MobileAnim.per_os({ android: MobileAnim.fade({}) })))], [])
}
