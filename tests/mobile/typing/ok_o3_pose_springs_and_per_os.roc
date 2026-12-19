import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	enter : MobileAnim
	enter = MobileAnim.per_os({
		android: MobileAnim.fly({ y: 24, duration: 200 }),
		ios: MobileAnim.scale({ start: 0.5, timing: Spring({ stiffness: 300, damping: 30 }) }),
	}).stagger(40)

	view : View({ n : I64, s : Str })
	view = Mobile.column(
		[Mobile.pose({ dy: 320, opacity: 0.5, timing: Spring({}) }), Mobile.pose_of(|m| { dx: m.n.to_dec() })],
		[Mobile.text([Mobile.pose({ rotate: 90, duration: 120, timing: Curve(Linear) }), Mobile.Prop.one(MobileAnim.intro(enter))], [])],
	)
}
