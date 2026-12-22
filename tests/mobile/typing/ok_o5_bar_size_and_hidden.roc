import core.View
import mobile.Mobile

Case :: [].{
	bar : Mobile.BarSize -> View({})
	bar = |size| View.node("bar", [Static("size", Mobile.bar_size_word(size)), Static("hidden", "")], [])

	view : View({})
	view = View.node("screen", [], [Case.bar(Large), Case.bar(Small)])
}
