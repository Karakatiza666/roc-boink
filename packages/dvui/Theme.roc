import Color

## A window's theme: six seed colors, from which every role of `Color.Role`
## is derived in Roc (as Terrocotta's palette). The text on a filled role is
## the seed (background or text) farther from the fill by luma. The host gets
## the resolved `name=#rrggbbaa` table (`to_wire`), so a token resolves with no
## Roc call, and a theme switch (`Dvui.theme_of`) is one hole per window.
## A theme is a record: `{ background: 0xfbfaf6, text: 0x1f1c17, primary: 0x9b4a32 }`
## (success, warning, danger have defaults), `extra` adds app tokens
## (`Token(Custom("chart"))`) and `overrides` pins any derived role.
Theme := {
	background : Color,
	text : Color,
	primary : Color,
	success : Color ?? 0x12664f,
	warning : Color ?? 0xb77e33,
	danger : Color ?? 0xc3423f,

	## App tokens: `Token(Custom("brand"))`.
	extra : List((Str, Color)) ?? [],

	## Override any derived role.
	overrides : List((Color.Role, Color)) ?? [],
}.{

	## Light: white surface, near-black text, blue primary.
	light : Theme
	light = { background: 0xffffff, text: 0x141414, primary: 0x2864dc }

	## Dark: near-black surface, light text, light blue primary.
	dark : Theme
	dark = { background: 0x18181c, text: 0xe6e6e6, primary: 0x5a96ff, warning: 0xffc14e }

	## Every role with its color, then the extras.
	roles : Theme -> List((Color.Role, Color))
	roles = |t| {
		bg = t.background
		fg = t.text
		derived = [
			(Surface, bg),
			(SurfaceSubtle, Color.mix(bg, fg, 26)),
			(SurfaceInverse, Color.mix(fg, bg, 85)),
			(Text, fg),
			(TextMuted, Color.mix(fg, bg, 110)),
			(TextInverse, bg),
			(Border, Color.mix(bg, fg, 64)),
			(Control, Color.mix(bg, fg, 38)),
			(ControlText, fg),
			(Focus, t.primary),
			(Selection, Color.mix(bg, t.primary, 90)),
			(Primary, t.primary),
			(PrimaryText, readable(t.primary, bg, fg)),
			(PrimaryWeak, Color.mix(bg, t.primary, 46)),
			(PrimaryStrong, Color.mix(t.primary, fg, 26)),
			(Success, t.success),
			(SuccessText, readable(t.success, bg, fg)),
			(Warning, t.warning),
			(WarningText, readable(t.warning, bg, fg)),
			(Danger, t.danger),
			(DangerText, readable(t.danger, bg, fg)),
		]
		over = derived.map(|(r, c)| (r, t.overrides.find_first(|(o, _)| o == r).map_ok(|(_, oc)| oc) ?? c))
		over.concat(t.extra.map(|(n, c)| (Custom(n), c)))
	}

	## The wire value of the `theme` prop (`name=#rrggbbaa;...`).
	to_wire : Theme -> Str
	to_wire = |t| Str.join_with(Theme.roles(t).map(|(r, c)| "${Color.role_name(r)}=${Color.to_wire(c)}"), ";")
}

# The seed (background or text) that reads better on `fill` (by luma; a sketch of
# Terrocotta's contrast-ratio choice).
readable : Color, Color, Color -> Color
readable = |fill, a, b| if (diff(luma(fill), luma(a)) >= diff(luma(fill), luma(b))) a else b

luma : Color -> U32
luma = |c|
	match c {
		Rgb(r, g, b) => (r.to_u32() * 299 + g.to_u32() * 587 + b.to_u32() * 114) // 1000
		Rgba(r, g, b, _) => (r.to_u32() * 299 + g.to_u32() * 587 + b.to_u32() * 114) // 1000
		_ => 128
	}

diff : U32, U32 -> U32
diff = |x, y| if (x > y) x - y else y - x

expect Theme.roles(Theme.light).len() == 21
expect Theme.to_wire({ background: 0xffffff, text: 0x000000, primary: 0x2864dc, extra: [("brand", 0xff0000)] }).ends_with("x_brand=#ff0000ff")
