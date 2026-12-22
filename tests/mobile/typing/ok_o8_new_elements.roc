import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : U8, on : Bool, s : Str })
	view = Mobile.scroll(
		[Mobile.spacing(8), Mobile.align_x(Center)],
		[
			Mobile.switch([Mobile.title("Wifi"), Mobile.checked_of(|m| m.on), Mobile.on_toggle(|on, m| { ..m, on })]),
			Mobile.slider(0, 10, [Mobile.step(1), Mobile.number_of(|m| m.n), Mobile.on_number(|_, m| m)]),
			Mobile.text_field([Mobile.secure(Bool.True), Mobile.keyboard(Email), Mobile.lines(2), Mobile.autofill(Password), Mobile.value_of(|m| m.s)]),
		],
	)
}
