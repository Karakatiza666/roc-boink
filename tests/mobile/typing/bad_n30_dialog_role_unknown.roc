# expect: Mobile.ButtonRole
import core.View
import mobile.Mobile

Case :: [].{
	view : View({})
	view = View.node("dialog", [Static("title", "Delete?")], [View.node("button", [Static("role", Mobile.button_role_word(Ok))], [])])
}
