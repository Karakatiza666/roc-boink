app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Style
import dvui.Theme
import core.View
import core.Ctx

# Status styles and theme roles on DVUI (the Dvui rework, docs/gpu/DESIGN.md 4.9):
# `Dvui.styled` sampled into `hover:`/`pressed:`/`disabled:` props, the host's
# `disabled:` state (no gray, the style is the disabled look), a `bg_of` hole that goes
# back to `Default` (the "" reset), and a seed theme. tests/dvui/scripts/styled.scm
# compares the style facts with golden files.
Model : { on : Bool, marked : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.False, marked: Bool.True }

primary : Style.Status -> Style
primary = |st|
	Style.new
		.radius(6)
		.pad_xy(12, 6)
		.fg(if (st.disabled) Token(TextMuted) else Token(PrimaryText))
		.bg(if (st.disabled) Token(Control) else if (st.pressed) Token(PrimaryStrong) else if (st.hovered) Token(PrimaryWeak) else Token(Primary))

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Styled"), Dvui.size(320, 200), Dvui.theme({ background: 0xffffff, text: 0x202020, primary: 0x1f5f8b, extra: [("mark", 0xffe08a)] })],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.pad(8).gap(8)],
				[
					Dvui.checkbox([Dvui.id("on"), Dvui.checked_of(|m| m.on), Dvui.on_toggle(|b, m| { ..m, on: b })], [Dvui.text("enabled")]),
					Dvui.button([Dvui.id("go"), Dvui.styled(primary), Dvui.disabled_of(|m| !m.on), Dvui.on_click(|m| { ..m, marked: !m.marked })], [Dvui.text("go")]),
					# A plain disabled button: grayed by the host (no `disabled:` style).
					Dvui.button([Dvui.id("plain"), Dvui.disabled_of(|m| !m.on)], [Dvui.text("plain")]),
					Dvui.label([Dvui.id("mark"), Dvui.bg_of(|m| if (m.marked) Token(Custom("mark")) else Default)], [Dvui.text("mark")]),
				],
			),
		],
	)
