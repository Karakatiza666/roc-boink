# expect: Mobile.BarSize
import core.View
import mobile.Mobile

Case :: [].{
	view : View({})
	view = View.node("bar", [Static("size", Mobile.bar_size_word(Medium))], [])
}
