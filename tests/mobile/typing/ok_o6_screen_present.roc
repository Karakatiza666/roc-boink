import core.View
import mobile.Mobile

Case :: [].{
	screen : Mobile.Screen
	screen = { present: HalfSheet }

	view : View({})
	view = View.node("screen", [Static("present", Mobile.present_word(Case.screen.present))], [])
}
