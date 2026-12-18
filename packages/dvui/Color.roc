## A color: an sRGB value, a role of the window's theme, or the widget's default.
## A hex literal is a color: `Dvui.bg(0x2864dc)`. A role is checked by the
## compiler (`Token(Primry)` is an error with a hint), where the old string
## tokens failed silently. Wire: `"#rrggbbaa"`, `"@role"`, `""` (Default).
Color := [
	## The theme's or the widget's own color (no prop is written).
	Default,
	Rgb(U8, U8, U8),
	Rgba(U8, U8, U8, U8),

	## A role of the window's theme: resolved by the host, so a theme switch is one hole.
	Token(Color.Role),
].{

	## The roles every theme defines (`Theme.from_seed` derives them all).
	## `Custom` names an extra token of the app's theme (`Theme.extra`).
	Role : [
		Surface,
		SurfaceSubtle,
		SurfaceInverse,
		Text,
		TextMuted,
		TextInverse,
		Border,
		Control,
		ControlText,
		Focus,
		Selection,
		Primary,
		PrimaryText,
		PrimaryWeak,
		PrimaryStrong,
		Success,
		SuccessText,
		Warning,
		WarningText,
		Danger,
		DangerText,

		## State shades (hover and press fills), derived like Terrocotta's state layers;
		## built-in widgets use them too (the host's DVUI theme).
		SurfaceHover,
		SurfacePress,
		ControlHover,
		ControlPress,
		PrimaryHover,
		PrimaryPress,
		DangerHover,
		DangerPress,
		Custom(Str),
	]

	from_numeral : Numeral -> Try(Color, [InvalidNumeral(Str)])
	from_numeral = |n|
		match U32.from_numeral(n) {
			Ok(v) if v <= 0xffffff => Ok(Color.hex(v))
			_ => Err(InvalidNumeral("a color is 0xRRGGBB"))
		}

	hex : U32 -> Color
	hex = |v| Rgb(((v // 65536) % 256).to_u8_wrap(), ((v // 256) % 256).to_u8_wrap(), (v % 256).to_u8_wrap())

	alpha : Color, U8 -> Color
	alpha = |c, a|
		match c {
			Rgb(r, g, b) => Rgba(r, g, b, a)
			Rgba(r, g, b, _) => Rgba(r, g, b, a)
			other => other
		}

	is_eq : _

	## The wire value (`"#rrggbbaa"`, `"@token"`, `""` for Default).
	to_wire : Color -> Str
	to_wire = |c|
		match c {
			Default => ""
			Rgb(r, g, b) => "#${hex2(r)}${hex2(g)}${hex2(b)}ff"
			Rgba(r, g, b, a) => "#${hex2(r)}${hex2(g)}${hex2(b)}${hex2(a)}"
			Token(role) => "@${Color.role_name(role)}"
		}

	role_name : Color.Role -> Str
	role_name = |r|
		match r {
			Surface => "surface"
			SurfaceSubtle => "surface_subtle"
			SurfaceInverse => "surface_inverse"
			Text => "text"
			TextMuted => "text_muted"
			TextInverse => "text_inverse"
			Border => "border"
			Control => "control"
			ControlText => "control_text"
			Focus => "focus"
			Selection => "selection"
			Primary => "primary"
			PrimaryText => "primary_text"
			PrimaryWeak => "primary_weak"
			PrimaryStrong => "primary_strong"
			Success => "success"
			SuccessText => "success_text"
			Warning => "warning"
			WarningText => "warning_text"
			Danger => "danger"
			DangerText => "danger_text"
			SurfaceHover => "surface_hover"
			SurfacePress => "surface_press"
			ControlHover => "control_hover"
			ControlPress => "control_press"
			PrimaryHover => "primary_hover"
			PrimaryPress => "primary_press"
			DangerHover => "danger_hover"
			DangerPress => "danger_press"
			Custom(name) => "x_${name}"
		}

	## The WCAG 2 contrast ratio of two opaque colors (1 to 21; 4.5 is the minimum
	## for body text). Tokens and `Default` count as mid gray.
	contrast : Color, Color -> F64
	contrast = |a, b| {
		la = rel_luminance(a)
		lb = rel_luminance(b)
		hi = if (la > lb) la else lb
		lo = if (la > lb) lb else la
		(hi + 0.05) / (lo + 0.05)
	}

	## Mix toward `to` by `amount` / 255 (opaque colors; tokens are returned unchanged).
	mix : Color, Color, U8 -> Color
	mix = |from, to, amount|
		match (from, to) {
			(Rgb(r1, g1, b1), Rgb(r2, g2, b2)) => Rgb(ch(r1, r2, amount), ch(g1, g2, amount), ch(b1, b2, amount))
			_ => from
		}
}

ch : U8, U8, U8 -> U8
ch = |a, b, t| ((a.to_u32() * (255 - t.to_u32()) + b.to_u32() * t.to_u32()) // 255).to_u8_wrap()

# WCAG relative luminance of an sRGB color.
rel_luminance : Color -> F64
rel_luminance = |c|
	match c {
		Rgb(r, g, b) => 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
		Rgba(r, g, b, _) => 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
		_ => 0.2
	}

lin : U8 -> F64
lin = |v| {
	x = v.to_f64() / 255.0
	if (x <= 0.04045) x / 12.92 else F64.pow((x + 0.055) / 1.055, 2.4)
}

hex2 : U8 -> Str
hex2 = |b| {
	digits = "0123456789abcdef".to_utf8()
	Str.from_utf8_lossy([digits.get((b // 16).to_u64()) ?? '0', digits.get((b % 16).to_u64()) ?? '0'])
}

expect Color.to_wire(0x2864dc) == "#2864dcff"
expect Color.to_wire(Token(PrimaryWeak)) == "@primary_weak"
expect Color.mix(0x000000, 0xffffff, 255) == 0xffffff
expect Color.contrast(0x000000, 0xffffff) > 20.9
expect Color.contrast(0x777777, 0x777777) < 1.01
