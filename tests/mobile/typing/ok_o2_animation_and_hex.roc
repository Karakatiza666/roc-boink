import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	spin : MobileAnim
	spin = MobileAnim.keyframes({ duration: 200, easing: Linear, frames: [(0, { rotate: 90 }), (1, {})] })

	view : View({ n : I64, s : Str })
	view = Mobile.text(
		[Mobile.Prop.one(MobileAnim.intro(spin)), Mobile.Prop.one(MobileAnim.intro(MobileAnim.fade({}))), Mobile.color(Hex(0x0a0b0c))],
		[],
	)
}
