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
		control = Color.mix(bg, fg, 38)
		# Batch 3B: a fill's hover and press shades move away from the text drawn on it
		# (toward the other seed), so that text stays readable on every shade.
		primary_text = readable(t.primary, bg, fg)
		danger_text = readable(t.danger, bg, fg)
		away = |text| if (text == bg) fg else bg
		derived = [
			(Surface, bg),
			(SurfaceSubtle, Color.mix(bg, fg, 26)),
			(SurfaceInverse, Color.mix(fg, bg, 85)),
			(Text, fg),
			(TextMuted, Color.mix(fg, bg, 110)),
			(TextInverse, bg),
			(Border, Color.mix(bg, fg, 64)),
			(Control, control),
			(ControlText, fg),
			(Focus, t.primary),
			(Selection, Color.mix(bg, t.primary, 90)),
			(Primary, t.primary),
			(PrimaryText, primary_text),
			(PrimaryWeak, Color.mix(bg, t.primary, 46)),
			(PrimaryStrong, Color.mix(t.primary, fg, 26)),
			(Success, t.success),
			(SuccessText, readable(t.success, bg, fg)),
			(Warning, t.warning),
			(WarningText, readable(t.warning, bg, fg)),
			(Danger, t.danger),
			(DangerText, danger_text),
			# State shades: toward the text seed (darker on a light theme, lighter on a dark one).
			(SurfaceHover, Color.mix(bg, fg, 20)),
			(SurfacePress, Color.mix(bg, fg, 40)),
			(ControlHover, Color.mix(control, fg, 30)),
			(ControlPress, Color.mix(control, fg, 60)),
			(PrimaryHover, Color.mix(t.primary, away(primary_text), 40)),
			(PrimaryPress, Color.mix(t.primary, away(primary_text), 80)),
			(DangerHover, Color.mix(t.danger, away(danger_text), 40)),
			(DangerPress, Color.mix(t.danger, away(danger_text), 80)),
		]
		over = derived.map(|(r, c)| (r, t.overrides.find_first(|(o, _)| o == r).map_ok(|(_, oc)| oc) ?? c))
		over.concat(t.extra.map(|(n, c)| (Custom(n), c)))
	}

	## The pairs of roles whose contrast is below WCAG's minimum, as messages
	## (`expect Theme.validate(brand) == []`): body text and text on controls and
	## primary fills 4.5, muted text, status text, the focus ring and the text of
	## primary and danger fills on their hover and press shades 3.
	validate : Theme -> List(Str)
	validate = |t| {
		rs = Theme.roles(t)
		get = |r| rs.find_first(|(x, _)| x == r).map_ok(|(_, c)| c) ?? Default
		checks = [
			(Text, Surface, 4.5),
			(TextMuted, Surface, 3.0),
			(ControlText, Control, 4.5),
			(PrimaryText, Primary, 4.5),
			(SuccessText, Success, 3.0),
			(WarningText, Warning, 3.0),
			(DangerText, Danger, 3.0),
			(Focus, Surface, 3.0),
			# Batch 3B: the text of a primary or danger fill on its hover and press shades.
			(PrimaryText, PrimaryHover, 3.0),
			(PrimaryText, PrimaryPress, 3.0),
			(DangerText, DangerHover, 3.0),
			(DangerText, DangerPress, 3.0),
		]
		checks.keep_oks(
			|(f, b, min)| {
				ratio = Color.contrast(get(f), get(b))
				if (ratio < min) Ok("${Color.role_name(f)} on ${Color.role_name(b)}: contrast ${ratio.to_str()} < ${min.to_str()}") else Err(Fine)
			},
		)
	}

	## The wire value of the `theme` prop (`name=#rrggbbaa;...`).
	to_wire : Theme -> Str
	to_wire = |t| Str.join_with(Theme.roles(t).map(|(r, c)| "${Color.role_name(r)}=${Color.to_wire(c)}"), ";")
}

# The seed (background or text) with the higher WCAG contrast on `fill`
# (Terrocotta's choice; batch 2B, was a luma distance).
readable : Color, Color, Color -> Color
readable = |fill, a, b| if (Color.contrast(fill, a) >= Color.contrast(fill, b)) a else b

expect Theme.roles(Theme.light).len() == 29
expect Theme.validate(Theme.light) == []
expect Theme.validate(Theme.dark) == []
expect Theme.validate({ background: 0xffffff, text: 0xdddddd, primary: 0x2864dc }).len() > 0
expect Theme.to_wire({ background: 0xffffff, text: 0x000000, primary: 0x2864dc, extra: [("brand", 0xff0000)] }).ends_with("x_brand=#ff0000ff")
