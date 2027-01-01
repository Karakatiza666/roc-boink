# expect: accepts_fill
import core.View
import mobile.Mobile

Case :: [].{
	view : View({})
	view = Mobile.button([Mobile.fill(Surface)], [])
}
