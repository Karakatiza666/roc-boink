import Io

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
##
## A `Controls` is numbers only. A game can keep it in its state, pick one of two with `if`, or
## pass it to a function, and none of that copies a list of the game.
##
## The input block of the host is words from byte 56 of `Frame.Raw.fixed`, little-endian. A host
## that has no devices sends words 0 to 22, and a missing word is 0.
##
## | Words | Content |
## | --- | --- |
## | 0 to 7 | keys down, one bit for each key in the order of `Key`, low bit first |
## | 8 to 15 | keys pressed since the last vsync turn |
## | 16, 17 | pointer x, y (F32, device pixels) |
## | 18, 19 | mouse motion dx, dy (F32, CSS pixels) |
## | 20, 21 | mouse buttons held, pressed (bits in the order of `Button`) |
## | 22 | bit 0 pointer locked, bit 1 focused, bit 2 a touch device, bit 3 the pointer is over the window, bits 8 to 15 a count that changes with the key labels |
## | 23 to 26 | keys released |
## | 27 | mouse buttons released |
## | 28 to 30 | wheel dx, dy (F32, CSS pixels), zoom (F32, log2 of the scale) |
## | 31 | wheel notches x, y (two I16, x in the low half) |
## | 32 to 34 | surface width, height (U32, device pixels), pixels of one CSS pixel (F32) |
## | 35 to 37 | virtual buttons (`data-control`) down, pressed, released |
## | 38, 39 | rotation of the device: yaw, pitch (F32, radians) |
## | 40 to 71 | 4 gamepads of 8 words |
## | 72 to 151 | 10 touches of 8 words |
## | 152 | count of changes, at most 16 |
## | 153 to 168 | changes of buttons, oldest first |
##
## Gamepad, words from 40 + 8 i:
##
## | Word | Content |
## | --- | --- |
## | 0 | bit 0 connected, bits 1 to 3 family (0 Xbox, 1 PlayStation, 2 Nintendo, 3 Steam, 4 other), bit 4 rumble, bits 16 to 31 generation |
## | 1 to 3 | buttons down, pressed, released. Bits 0 to 16 are the buttons of the W3C standard gamepad, 17 the touchpad, 18 to 21 the paddles, 22 to 25 the left stick up, down, left, right, 26 to 29 the right stick |
## | 4, 5 | left stick, right stick (x in the low half, y in the high half, I16, 32767 is right and down) |
## | 6 | triggers (left in the low half, right in the high half, U16, 65535 is fully pressed) |
## | 7 | 0 |
##
## `L2`, `R2` and the directions of the sticks go down at 0.5 and up below 0.4.
##
## Touch, words from 72 + 8 i:
##
## | Word | Content |
## | --- | --- |
## | 0 | 0 for a free slot, else bit 0 set, bit 1 began, bit 2 ended, bit 3 canceled, bits 8 to 31 id |
## | 1 to 6 | x, y, dx, dy, start x, start y (F32, device pixels) |
## | 7 | age in ms |
##
## An ended touch stays for one vsync turn. Change: bits 0 to 9 the source (a key 0 to 127, a
## mouse button 128 to 159, a gamepad button 160 to 191, a virtual button 192 to 223), bit 10
## down, bits 11 and 12 the gamepad, bits 13 to 31 the age before `now_ns` in units of 0.1 ms.
Controls :: { g0 : Eight, g1 : Eight, g2 : Eight, g3 : Eight, g4 : Eight, g5 : Eight, g6 : Eight, g7 : Eight, g8 : Eight, g9 : Eight, g10 : Eight }.{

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
		F13,
		F14,
		F15,
		F16,
		F17,
		F18,
		F19,
		F20,
		F21,
		F22,
		F23,
		F24,
		IntlBackslash,
		IntlRo,
		IntlYen,
		ContextMenu,
		NumLock,
	]

	## The buttons of the pointer. `Back` and `Forward` are the side buttons of a mouse.
	Button : [Primary, Secondary, Middle, Back, Forward]

	## The maker of a gamepad, for the pictures of its buttons.
	Family : [Xbox, PlayStation, Nintendo, Steam, Other]

	## `generation` changes when another gamepad takes the slot. `rumble`: the motors work.
	Pad : { connected : Bool, family : Controls.Family, generation : U32, rumble : Bool }

	## One finger. Lengths are device pixels from the top left corner of the surface. `dx`, `dy`:
	## the motion since the last vsync turn. A short tap can have `began` and `ended` in one turn.
	Touch : { id : U32, x : F32, y : F32, dx : F32, dy : F32, start_x : F32, start_y : F32, age_ms : U32, began : Bool, ended : Bool, canceled : Bool }

	## Whether `key` is held.
	key_down : Controls, Controls.Key -> Bool
	key_down = |c, key| bit(c.word(bit_of(key) // 32), bit_of(key))

	## Whether `key` went down since the last frame. A repeat of a held key is not one.
	key_pressed : Controls, Controls.Key -> Bool
	key_pressed = |c, key| bit(c.word(8 + bit_of(key) // 32), bit_of(key))

	## Whether `key` went up since the last frame.
	key_released : Controls, Controls.Key -> Bool
	key_released = |c, key| bit(c.more_word(23 + bit_of(key) // 32), bit_of(key))

	## The place of the pointer, in device pixels from the top left corner of the surface (with no
	## surface: of the window), as `Frame.Input.surface` measures it. It can be outside.
	pointer : Controls -> { x : F32, y : F32 }
	pointer = |c| { x: F32.from_bits(c.word(16)), y: F32.from_bits(c.word(17)) }

	## The motion of the mouse since the last frame in CSS pixels. Under the pointer lock it is
	## the raw motion.
	mouse_delta : Controls -> { dx : F32, dy : F32 }
	mouse_delta = |c| { dx: F32.from_bits(c.word(18)), dy: F32.from_bits(c.word(19)) }

	## Whether `button` is held. A press counts when it is on the surface, or under the lock.
	button_down : Controls, Controls.Button -> Bool
	button_down = |c, b| c.word(20).bitwise_and(mask(b)) != 0

	## Whether `button` went down since the last frame.
	button_pressed : Controls, Controls.Button -> Bool
	button_pressed = |c, b| c.word(21).bitwise_and(mask(b)) != 0

	## Whether `button` went up since the last frame.
	button_released : Controls, Controls.Button -> Bool
	button_released = |c, b| c.more_word(27).bitwise_and(mask(b)) != 0

	## Whether the pointer lock holds the mouse (`onpointerdown|lock`).
	pointer_locked : Controls -> Bool
	pointer_locked = |c| c.word(22).bitwise_and(1) != 0

	## Whether the pointer is over the window, so that `pointer` is where it is now. False after
	## it left, and after a finger went up.
	pointer_over : Controls -> Bool
	pointer_over = |c| c.word(22).bitwise_and(8) != 0

	## Whether the window has the focus. A host that sends no focus gives False.
	focused : Controls -> Bool
	focused = |c| c.word(22).bitwise_and(2) != 0

	## Whether the main pointer of the machine is a finger: a phone or a tablet. A laptop with a
	## touch screen and a mouse gives False. It says what to show before the player has used any
	## device; after that the device of the last input counts.
	touch_first : Controls -> Bool
	touch_first = |c| c.word(22).bitwise_and(4) != 0

	## The motion of the wheel since the last frame in CSS pixels. `zoom` is the pinch of a
	## trackpad, as the log2 of the scale.
	wheel : Controls -> { dx : F32, dy : F32, zoom : F32 }
	wheel = |c| { dx: more(c, 28), dy: more(c, 29), zoom: more(c, 30) }

	## The gamepad in slot `i`, 0 to 3. A slot past the end is not connected.
	pad : Controls, U64 -> Controls.Pad
	pad = |c, i| {
		info = if (i < 4) c.more_word(40 + 8 * i) else 0
		family = match info.shr_zf_wrap(1).bitwise_and(7) {
			0 => Xbox
			1 => PlayStation
			2 => Nintendo
			3 => Steam
			_ => Other
		}
		{ connected: info.bitwise_and(1) != 0, family, generation: info.shr_zf_wrap(16), rumble: info.bitwise_and(16) != 0 }
	}

	## The touches that began on the surface, at most 10.
	fold_touches : Controls, s, (s, Controls.Touch -> s) -> s
	fold_touches = |c, init, f| {
		var $acc = init
		var $i = 0.U64
		while $i < 10 {
			at = 72 + 8 * $i
			info = c.more_word(at)
			if info != 0 {
				$acc = f(
					$acc,
					{
						id: info.shr_zf_wrap(8),
						began: info.bitwise_and(2) != 0,
						ended: info.bitwise_and(4) != 0,
						canceled: info.bitwise_and(8) != 0,
						x: more(c, at + 1),
						y: more(c, at + 2),
						dx: more(c, at + 3),
						dy: more(c, at + 4),
						start_x: more(c, at + 5),
						start_y: more(c, at + 6),
						age_ms: c.more_word(at + 7),
					},
				)
			}
			$i = $i + 1
		}
		$acc
	}

	## Word `i` of the input block, for an engine that reads the keys and the pointer: 0 to 22.
	word : Controls, U64 -> U32
	word = |c, i| {
		group = match i // 16 {
			0 => c.g0
			1 => c.g1
			2 => c.g2
			3 => c.g3
			4 => c.g4
			5 => c.g5
			6 => c.g6
			7 => c.g7
			8 => c.g8
			9 => c.g9
			10 => c.g10
			_ => zeros
		}
		half(group, i % 16) + mark(c)
	}

	## Word `i` of the input block, 0 to 168. The web site of an app that calls it gets
	## devices.js, which fills the words from 23 up. `word` gives 0 for them there.
	more_word : Controls, U64 -> U32
	more_word = |c, i| c.word(i) + device_mark(c)

	## For platforms: the input block from byte `at` of `Frame.Raw.fixed`.
	decode : List(U8), U64 -> Controls
	decode = |block, at| {
		group = |k| eight(block, at + 64 * k)
		{ g0: group(0), g1: group(1), g2: group(2), g3: group(3), g4: group(4), g5: group(5), g6: group(6), g7: group(7), g8: group(8), g9: group(9), g10: { ..zeros, a: wide(block, at + 640), b: wide(block, at + 648), c: wide(block, at + 656), d: wide(block, at + 664), e: low(wide(block, at + 672)) } }
	}

	## The labels of the keys on the layout of the user: lines of `code TAB label`, with the W3C
	## `code` name. A key with no line has no known label. "" when the host knows none.
	labels! : Io(s) => Str
	labels! = |io| {
		a = io.op!(157, 0, devices_mark, [])
		if (a.status == 200) a.text else ""
	}

	## The port of the host for `Encoder.post` to devices. A host without them ignores the post,
	## and no post gives mail. The bytes are words: contract 1, then records. The header of a
	## record has the op in the low 16 bits and the length in words, header included, in the high 16.
	##
	## | Header | Words after it |
	## | --- | --- |
	## | 0x0005_0001 rumble | gamepad 0 to 3 or 4 for the phone, low motor (F32, 0 to 1), high motor (F32, 0 to 1), ms |
	## | 0x0002_0002 focus | 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press |
	##
	## A new rumble replaces the last one of its gamepad, and 0 ms stops it. Focus moves among the
	## elements of the page or window that can have the focus, outside of text input. `press`
	## acts on the focused element before any move of the same post. With no focus, or with the
	## focus on the surface of the game, it only gives the focus to the first element. A press by a
	## post is not an action of the user for a browser, so it cannot start audio or open a file
	## dialog.
	port : U32
	port = 0x80000002
}

# 16 words of the block, two in each number with the first in the low half. Fields and not a list:
# with a list in `Controls`, a step that picked one of two with `if` copied the lists of its state
# (tests/copies, case mapped_chosen).
Eight : { a : U64, b : U64, c : U64, d : U64, e : U64, f : U64, g : U64, h : U64 }

zeros : Eight
zeros = { a: 0, b: 0, c: 0, d: 0, e: 0, f: 0, g: 0, h: 0 }

eight : List(U8), U64 -> Eight
eight = |b, at| { a: wide(b, at), b: wide(b, at + 8), c: wide(b, at + 16), d: wide(b, at + 24), e: wide(b, at + 32), f: wide(b, at + 40), g: wide(b, at + 48), h: wide(b, at + 56) }

# The words at byte `at`. A missing word is 0.
wide : List(U8), U64 -> U64
wide = |b, at| (U32.from_le_bytes(b, at) ?? 0).to_u64() + (U32.from_le_bytes(b, at + 4) ?? 0).to_u64().shl_wrap(32)

low : U64 -> U64
low = |n| n.bitwise_and(0xFFFFFFFF)

half : Eight, U64 -> U32
half = |g, i| {
	pair = match i // 2 {
		0 => g.a
		1 => g.b
		2 => g.c
		3 => g.d
		4 => g.e
		5 => g.f
		6 => g.g
		_ => g.h
	}
	pair.shr_zf_wrap((32 * (i % 2)).to_u8_wrap()).to_u32_wrap()
}

more : Controls, U64 -> F32
more = |c, i| F32.from_bits(c.more_word(i))

bit : U32, U64 -> Bool
bit = |w, i| w.shr_zf_wrap((i % 32).to_u8_wrap()).bitwise_and(1) == 1

# Both marks are 0, and every read adds one in. The text is never read, because no host sets the
# top bit of word 22. The compiler cannot know that, so the text is in the wasm of an app that
# reads a fact, and in no other: `boink build` (zig/boink/src/site.zig) puts controls.js in the web
# site by `controls_mark`, and devices.js by `devices_mark`. The condition must depend on the
# block: the compiler removes a test of a constant, and the text with it. It must not `crash`: a
# `crash` that a step can reach costs the step its in-place updates.
mark : Controls -> U32
mark = |c| if (flags_of(c) >= 0x80000000) byte_of(controls_mark, c) else 0

device_mark : Controls -> U32
device_mark = |c| if (flags_of(c) >= 0x80000000) byte_of(devices_mark, c) else 0

byte_of : Str, Controls -> U32
byte_of = |text, c| (text.to_utf8().get(flags_of(c) % 16) ?? 0).to_u32()

# Word 22.
flags_of : Controls -> U64
flags_of = |c| low(c.g1.d)

controls_mark : Str
controls_mark = "boink:core.Controls"

devices_mark : Str
devices_mark = "boink:core.Controls+devices"

mask : Controls.Button -> U32
mask = |b|
	match b {
		Primary => 1
		Secondary => 2
		Middle => 4
		Back => 8
		Forward => 16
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
		F13 => 99
		F14 => 100
		F15 => 101
		F16 => 102
		F17 => 103
		F18 => 104
		F19 => 105
		F20 => 106
		F21 => 107
		F22 => 108
		F23 => 109
		F24 => 110
		IntlBackslash => 111
		IntlRo => 112
		IntlYen => 113
		ContextMenu => 114
		NumLock => 115
	}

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

# The input block after the 14 words before it, with these words and 0 for the rest.
with_words : List((U64, U32)) -> Controls
with_words = |ws| Controls.decode(le(ws.fold(List.repeat(0.U32, 183), |l, (i, w)| l.set(14 + i, w) ?? [])), 56)

one : U32
one = 0x3F800000

# The last key has the last bit in use, and the side buttons have the bits 3 and 4.
expect with_words([(3, 0x0008_0000)]).key_down(NumLock) and with_words([(11, 0x0008_0000)]).key_pressed(NumLock)

expect with_words([(3, 8)]).key_down(F13) and !with_words([(3, 8)]).key_down(NumpadEnter)

expect with_words([(20, 8)]).button_down(Back) and with_words([(21, 16)]).button_pressed(Forward) and !with_words([(20, 8)]).button_down(Forward)

expect {
	c = with_words([(23, 1), (26, 0x0008_0000), (27, 2)])
	c.key_released(KeyA) and c.key_released(NumLock) and !c.key_released(KeyB) and !c.key_down(KeyA) and c.button_released(Secondary) and !c.button_released(Primary)
}

expect with_words([(22, 4)]).touch_first() and !with_words([(22, 4)]).focused() and !with_words([(22, 3)]).touch_first()
expect with_words([(22, 2)]).focused() and !with_words([(22, 2)]).pointer_locked() and !with_words([(22, 1)]).focused()

expect {
	w = with_words([(28, one), (29, 0x40000000), (30, 0xBF800000)]).wheel()
	(w.dx.to_bits(), w.dy.to_bits(), w.zoom.to_bits()) == (one, 0x40000000, 0xBF800000)
}

# Slot 1: connected, Nintendo, rumble, generation 7.
expect with_words([(48, 0x0007_0015)]).pad(1) == { connected: True, family: Nintendo, generation: 7, rumble: True }

expect [0, 2, 4, 6, 8, 14].map(|info| with_words([(40, info)]).pad(0).family) == [Xbox, PlayStation, Nintendo, Steam, Other, Other]

# Slot 4 would be the first touch.
expect !with_words([(72, 1)]).pad(4).connected and !with_words([(48, 1)]).pad(0).connected

touches : Controls -> List(Controls.Touch)
touches = |c| c.fold_touches([], |l, t| l.append(t))

expect
	match touches(with_words([(72 + 72, 0x0000_0503), (145, one), (146, 0x40000000), (147, 0x40400000), (148, 0x40800000), (149, 0x40A00000), (150, 0x40C00000), (151, 30)])) {
		[t] => t.id == 5 and t.began and !t.ended and !t.canceled and [t.x, t.y, t.dx, t.dy, t.start_x, t.start_y].map(|v| v.to_bits()) == [one, 0x40000000, 0x40400000, 0x40800000, 0x40A00000, 0x40C00000] and t.age_ms == 30
		_ => False
	}

expect touches(with_words([(72, 0x0105), (88, 0x0209)])).map(|t| (t.id, t.began, t.ended, t.canceled)) == [(1, False, True, False), (2, False, False, True)]

expect with_words([(168, 9)]).more_word(168) == 9 and with_words([(22, 9)]).word(22) == 9

# A block of 0 words, and one of 37 words with no devices.
expect [Controls.decode([], 56), Controls.decode(le(List.repeat(0.U32, 37)), 56)].fold(
	True,
	|ok, c|
		ok and !c.key_down(KeyA) and !c.key_pressed(Space) and !c.key_released(KeyA) and !c.pointer_locked() and !c.focused() and !c.button_down(Primary) and !c.button_released(Primary) and c.pointer().x.to_bits() == 0 and c.wheel().zoom.to_bits() == 0 and !c.pad(0).connected and touches(c).is_empty() and c.more_word(168) == 0,
)
