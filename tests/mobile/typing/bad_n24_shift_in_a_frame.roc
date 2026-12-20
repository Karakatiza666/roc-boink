# expect: mx | MobileAnim.Frame
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.text([Mobile.Prop.one(MobileAnim.intro(MobileAnim.between({ closed: { mx: 1, my: 1 } })))], [])
}
