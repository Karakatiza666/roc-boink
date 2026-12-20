# expect: to_f64
import core.View
import mobile.Mobile
import mobile.MobileAnim

Case :: [].{
	view : View({ n : I64, s : Str })
	view = Mobile.progress(10, [Mobile.progress_of(|m| m.s)])
}
