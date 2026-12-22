import core.View
import mobile.Mobile

Case :: [].{
	action : Mobile.ButtonRole, Str -> View({})
	action = |role, title| View.node("button", [Static("role", Mobile.button_role_word(role))], [View.text(title)])

	view : View({})
	view = View.node("dialog", [Static("title", "Delete?")], [Case.action(Cancel, "Keep"), Case.action(Destructive, "Delete"), Case.action(Default, "Later")])
}
