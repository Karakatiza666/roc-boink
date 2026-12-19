# expect: MobileAnim.Pose
import core.View
import mobile.Mobile

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.column([Mobile.pose({ dyy: 320 })], [])
}
