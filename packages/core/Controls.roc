## The keys and the pointer of a game, as facts in `Frame.Input.controls`. The host gathers them
## between two frames; there is no handler and no allocation.
##
## ```roc
## step = |w, i| if i.controls.key_pressed(Space) jump(w) else w
## ```
##
## A level (`key_down`, `button_down`, `pointer`, `pointer_locked`) is the state at the turn. An
## edge (`key_pressed`, `button_pressed`) and the motion (`mouse_delta`) are what happened since
## the last `Vsync` turn: a tap between two frames reads as pressed. An `Arrival` turn has the
## levels only, so it takes no edge away from the next frame.
##
## Keys are of the whole page or window, except while a text field has the focus, and the keys of
## an IME composition are left out. A lost focus releases every key and button. The element's own
## handlers still run.
Controls :: { down : Bits, pressed : Bits, x : F32, y : F32, dx : F32, dy : F32, held : U32, clicked : U32, flags : U32 }.{

	## The physical key, by its W3C `code` name, the same on every layout.
	Key : [
		KeyA,
		KeyB,
		KeyC,
		KeyD,
		KeyE,
		KeyF,
		KeyG,
		KeyH,
		KeyI,
		KeyJ,
		KeyK,
		KeyL,
		KeyM,
		KeyN,
		KeyO,
		KeyP,
		KeyQ,
		KeyR,
		KeyS,
		KeyT,
		KeyU,
		KeyV,
		KeyW,
		KeyX,
		KeyY,
		KeyZ,
		Digit0,
		Digit1,
		Digit2,
		Digit3,
		Digit4,
		Digit5,
		Digit6,
		Digit7,
		Digit8,
		Digit9,
		Numpad0,
		Numpad1,
		Numpad2,
		Numpad3,
		Numpad4,
		Numpad5,
		Numpad6,
		Numpad7,
		Numpad8,
		Numpad9,
		F1,
		F2,
		F3,
		F4,
		F5,
		F6,
		F7,
		F8,
		F9,
		F10,
		F11,
		F12,
		Space,
		Enter,
		Escape,
		Tab,
		Backspace,
		ArrowUp,
		ArrowDown,
		ArrowLeft,
		ArrowRight,
		ShiftLeft,
		ShiftRight,
		ControlLeft,
		ControlRight,
		AltLeft,
		AltRight,
		MetaLeft,
		MetaRight,
		Minus,
		Equal,
		BracketLeft,
		BracketRight,
		Backslash,
		Semicolon,
		Quote,
		Backquote,
		Comma,
		Period,
		Slash,
		CapsLock,
		Insert,
		Delete,
		Home,
		End,
		PageUp,
		PageDown,
		NumpadAdd,
		NumpadSubtract,
		NumpadMultiply,
		NumpadDivide,
		NumpadDecimal,
		NumpadEnter,
	]

	## The buttons of the pointer: the left, the right and the middle one.
	Button : [Primary, Secondary, Middle]

	## Whether `key` is held.
	key_down : Controls, Controls.Key -> Bool
	key_down = |c, key| set_bit(c.down, bit_of(key) + mark(c.flags).to_u64())

	## Whether `key` went down since the last frame. A repeat of a held key is not one.
	key_pressed : Controls, Controls.Key -> Bool
	key_pressed = |c, key| set_bit(c.pressed, bit_of(key) + mark(c.flags).to_u64())

	## The place of the pointer, in device pixels from the top left corner of the surface (with no
	## surface: of the window), as `Frame.Input.surface` measures it. It can be outside.
	pointer : Controls -> { x : F32, y : F32 }
	pointer = |c| { x: c.x + mark(c.flags).to_f32(), y: c.y }

	## The motion of the mouse since the last frame in CSS pixels. Under the pointer lock it is
	## the raw motion.
	mouse_delta : Controls -> { dx : F32, dy : F32 }
	mouse_delta = |c| { dx: c.dx + mark(c.flags).to_f32(), dy: c.dy }

	## Whether `button` is held. A press counts when it is on the surface, or under the lock.
	button_down : Controls, Controls.Button -> Bool
	button_down = |c, b| c.held.bitwise_and(mask(b) + mark(c.flags)) != 0

	## Whether `button` went down since the last frame.
	button_pressed : Controls, Controls.Button -> Bool
	button_pressed = |c, b| c.clicked.bitwise_and(mask(b) + mark(c.flags)) != 0

	## Whether the pointer lock holds the mouse (`onpointerdown|lock`).
	pointer_locked : Controls -> Bool
	pointer_locked = |c| c.flags.bitwise_and(1 + mark(c.flags)) != 0

	## For platforms: the 23 words from byte `at` of `Frame.Raw.fixed`: keys down and keys pressed
	## (8 words of bits each, in the order of `Key`), then x, y, dx and dy (F32), the buttons held,
	## the buttons pressed and the flags (bit 0: locked). A missing word is 0.
	decode : List(U8), U64 -> Controls
	decode = |f, at| {
		bits = |from| { a: wide(f, from), b: wide(f, from + 8), c: wide(f, from + 16), d: wide(f, from + 24) }
		real = |from| F32.from_bits(word(f, from))
		{
			down: bits(at),
			pressed: bits(at + 32),
			x: real(at + 64),
			y: real(at + 68),
			dx: real(at + 72),
			dy: real(at + 76),
			held: word(f, at + 80),
			clicked: word(f, at + 84),
			flags: word(f, at + 88),
		}
	}
}

# 0, and every fact adds it in. The indexed text is never read (no host sets the top bit of the
# flags), but it is then in the wasm of an app that reads a fact, and in no other: `boink build`
# (`controls_mark` in zig/boink/src/site.zig) puts controls.js in the web site by it. It must not
# `crash`: a `crash` that a step can reach costs the step its in-place updates.
mark : U32 -> U32
mark = |flags|
	if flags.bitwise_and(0x80000000) != 0 {
		("boink:core.Controls".to_utf8().get(flags.bitwise_and(31).to_u64()) ?? 0).to_u32()
	} else {
		0
	}

Bits : { a : U64, b : U64, c : U64, d : U64 }

set_bit : Bits, U64 -> Bool
set_bit = |bits, i| {
	bits_word = match i // 64 {
		0 => bits.a
		1 => bits.b
		2 => bits.c
		_ => bits.d
	}
	bits_word.shr_zf_wrap((i % 64).to_u8_wrap()).bitwise_and(1) == 1
}

mask : Controls.Button -> U32
mask = |b|
	match b {
		Primary => 1
		Secondary => 2
		Middle => 4
	}

# The bit of each key, the order that every host writes.
bit_of : Controls.Key -> U64
bit_of = |key|
	match key {
		KeyA => 0
		KeyB => 1
		KeyC => 2
		KeyD => 3
		KeyE => 4
		KeyF => 5
		KeyG => 6
		KeyH => 7
		KeyI => 8
		KeyJ => 9
		KeyK => 10
		KeyL => 11
		KeyM => 12
		KeyN => 13
		KeyO => 14
		KeyP => 15
		KeyQ => 16
		KeyR => 17
		KeyS => 18
		KeyT => 19
		KeyU => 20
		KeyV => 21
		KeyW => 22
		KeyX => 23
		KeyY => 24
		KeyZ => 25
		Digit0 => 26
		Digit1 => 27
		Digit2 => 28
		Digit3 => 29
		Digit4 => 30
		Digit5 => 31
		Digit6 => 32
		Digit7 => 33
		Digit8 => 34
		Digit9 => 35
		Numpad0 => 36
		Numpad1 => 37
		Numpad2 => 38
		Numpad3 => 39
		Numpad4 => 40
		Numpad5 => 41
		Numpad6 => 42
		Numpad7 => 43
		Numpad8 => 44
		Numpad9 => 45
		F1 => 46
		F2 => 47
		F3 => 48
		F4 => 49
		F5 => 50
		F6 => 51
		F7 => 52
		F8 => 53
		F9 => 54
		F10 => 55
		F11 => 56
		F12 => 57
		Space => 58
		Enter => 59
		Escape => 60
		Tab => 61
		Backspace => 62
		ArrowUp => 63
		ArrowDown => 64
		ArrowLeft => 65
		ArrowRight => 66
		ShiftLeft => 67
		ShiftRight => 68
		ControlLeft => 69
		ControlRight => 70
		AltLeft => 71
		AltRight => 72
		MetaLeft => 73
		MetaRight => 74
		Minus => 75
		Equal => 76
		BracketLeft => 77
		BracketRight => 78
		Backslash => 79
		Semicolon => 80
		Quote => 81
		Backquote => 82
		Comma => 83
		Period => 84
		Slash => 85
		CapsLock => 86
		Insert => 87
		Delete => 88
		Home => 89
		End => 90
		PageUp => 91
		PageDown => 92
		NumpadAdd => 93
		NumpadSubtract => 94
		NumpadMultiply => 95
		NumpadDivide => 96
		NumpadDecimal => 97
		NumpadEnter => 98
	}

# The little-endian word at byte `at`; 0 past the end.
word : List(U8), U64 -> U32
word = |b, at| U32.from_le_bytes(b, at) ?? 0

# Two words, the low word first.
wide : List(U8), U64 -> U64
wide = |b, at| word(b, at).to_u64() + word(b, at + 4).to_u64().shl_wrap(32)

# ------------------------------------------------------------ tests

le : List(U32) -> List(U8)
le = |ws|
	ws.fold(
		[],
		|b, w|
			b.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()),
	)

# A, ArrowUp (bit 63) and ArrowDown (bit 64) down, NumpadEnter (bit 98) pressed; x 2, y 3, dx 4,
# dy -1; the primary button held, the middle one pressed, locked.
sample : Controls
sample = Controls.decode(le([9, 1, 0x80000000, 1, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0x40000000, 0x40400000, 0x40800000, 0xBF800000, 1, 4, 1]), 4)

expect sample.key_down(KeyA) and sample.key_down(ArrowUp) and sample.key_down(ArrowDown)

expect !sample.key_down(KeyB) and !sample.key_down(Backspace) and !sample.key_down(NumpadEnter)

expect sample.key_pressed(NumpadEnter) and !sample.key_pressed(KeyA) and !sample.key_pressed(NumpadDecimal)

expect sample.pointer().x.to_bits() == 0x40000000 and sample.pointer().y.to_bits() == 0x40400000

expect sample.mouse_delta().dx.to_bits() == 0x40800000 and sample.mouse_delta().dy.to_bits() == 0xBF800000

expect sample.button_down(Primary) and !sample.button_down(Middle) and sample.button_pressed(Middle) and !sample.button_pressed(Secondary)

expect sample.pointer_locked()

expect {
	none = Controls.decode([], 56)
	!none.key_down(KeyA) and !none.key_pressed(Space) and !none.pointer_locked() and !none.button_down(Primary) and none.pointer().x.to_bits() == 0
}
