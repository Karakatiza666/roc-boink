import core.View
import mobile.Mobile

Case :: [].{
	pad : U32 -> Mobile.Prop(s, w) where [w.accepts_padding : w -> {}]
	pad = |n| Mobile.padding(All(n))

	tone : {} -> Mobile.Prop(s, w) where [w.accepts_palette : w -> {}]
	tone = |{}| Mobile.palette({ primary: Set(Same(0x006a6a)) })

	view : View({ n : I64, s : Str })
	view = Mobile.column(
		[pad(4), tone({}), Mobile.palette_of(|_| {}), Mobile.spacing(8), Mobile.align_x(Center), Mobile.width(Fill), Mobile.height(Wrap), Mobile.id("c"), Mobile.aria_label("c")],
		[
			Mobile.row([pad(4), tone({}), Mobile.spacing(8), Mobile.align_y(Bottom)], []),
			Mobile.list([pad(4), tone({}), Mobile.spacing(8), Mobile.aria_label_of(|m| m.s)], []),
			Mobile.form([pad(4), tone({}), Mobile.spacing(8), Mobile.align_x(End), Mobile.on_submit(|m| m)], []),
			Mobile.text([Mobile.text_style(TitleLarge), Mobile.color(Secondary), Mobile.color_of(|_| Error)], []),
			Mobile.button([Mobile.variant(Tonal), Mobile.enabled_of(|_| Bool.True), Mobile.on_click(|m| m)], []),
			Mobile.submit_button([Mobile.variant(Filled)], []),
			Mobile.text_field([Mobile.placeholder("x"), Mobile.value_of(|m| m.s), Mobile.enabled_of(|_| Bool.True), Mobile.on_input(|t, m| { ..m, s: t })]),
			Mobile.checkbox([Mobile.title("t"), Mobile.title_of(|m| m.s), Mobile.checked_of(|_| Bool.True), Mobile.enabled_of(|_| Bool.True), Mobile.on_toggle(|_, m| m)]),
			Mobile.progress(10, [Mobile.progress_of(|m| m.n), Mobile.width(Fill), Mobile.pose({ opacity: 0.5 })]),
			Mobile.busy([Mobile.aria_label("busy"), Mobile.id("b")]),
			Mobile.picker(["A", "B"], [Mobile.selected_of(|m| m.s), Mobile.enabled_of(|_| Bool.True), Mobile.on_change(|t, m| { ..m, s: t })]),
		],
	)
}
