# expect: Mobile.Present
import core.View
import mobile.Mobile

Case :: [].{
	view : View({})
	view = View.node("screen", [Static("present", Mobile.present_word(Popover))], [])
}
