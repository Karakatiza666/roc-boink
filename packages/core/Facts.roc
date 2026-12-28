import Io

## What the host can do. A game asks when it wants another layout, such as touch buttons with
## `TouchFirst`. For everything else it makes the call and handles the error.
##
## ```roc
## facts = Facts.read!(io)
## if facts.can(TouchFirst) touch_layout else key_layout
## ```
##
## The wire: `Io.op!` kind 158 with `num` 0 and the mark as `text`. The answer is lines of
## `NAME VALUE` with a whole number. A host leaves out a fact that is 0.
Facts :: { lines : List((Str, U64)) }.{

	## `Cores`: the number of processor cores, 0 when unknown. The others are 1 or 0. `Audio`,
	## `Assets` and `Saves`: these modules work. `TextGlyphs`: `TextRaster` makes single
	## characters. `TextShaping`: it also shapes whole strings (Arabic, Devanagari). `Pads`:
	## gamepads. `Rumble`: the phone or a gamepad can rumble. `TouchFirst`: the main pointer is
	## a finger. `PointerLock`: the pointer can be locked. `KeyLabels`: `Controls.labels!` knows the
	## layout.
	Fact : [Cores, Audio, Assets, TextGlyphs, TextShaping, Saves, Pads, Rumble, TouchFirst, PointerLock, KeyLabels]

	## The facts of this host. On a host that does not know the call every fact is 0.
	read! : Io(s) => Facts
	read! = |io| {
		# The text is the mark that `boink build` (zig/boink/src/site.zig) finds in the wasm: then
		# the site gets devices.js.
		a = io.op!(158, 0, "boink:core.Facts", [])
		Facts.parse(if (a.status == 200) a.text else "")
	}

	## The value of a fact.
	number : Facts, Facts.Fact -> U64
	number = |f, fact| Facts.named(f, name_of(fact))

	## Whether a fact is not 0.
	can : Facts, Facts.Fact -> Bool
	can = |f, fact| Facts.number(f, fact) != 0

	## Lines of `NAME VALUE`. The value of a line that has no whole number is 0.
	parse : Str -> Facts
	parse = |t| {
		lines: t.split_on("\n").map(
			|line| {
				words = line.split_on(" ")
				(words.first() ?? "", U64.from_str(words.get(1) ?? "") ?? 0)
			},
		),
	}

	## The value of the first line with this name, 0 when there is none.
	named : Facts, Str -> U64
	named = |f, name|
		match f.lines.find_first(|(n, _)| n == name) {
			Ok((_, v)) => v
			Err(_) => 0
		}
}

name_of : Facts.Fact -> Str
name_of = |fact|
	match fact {
		Cores => "cores"
		Audio => "audio"
		Assets => "assets"
		TextGlyphs => "text-glyphs"
		TextShaping => "text-shaping"
		Saves => "saves"
		Pads => "pads"
		Rumble => "rumble"
		TouchFirst => "touch-first"
		PointerLock => "pointer-lock"
		KeyLabels => "key-labels"
	}

# ------------------------------------------------------------ tests

some : Facts
some = Facts.parse("cores 8\naudio 1\nsaves 0\nnew-fact 3\npads x\nrumble\n")

expect some.number(Cores) == 8 and some.can(Audio)

# A 0, a word that is no number, a name with no value, and a missing line.
expect !some.can(Saves) and !some.can(Pads) and !some.can(Rumble) and !some.can(Assets)

expect some.named("new-fact") == 3

expect !Facts.parse("").can(Audio) and Facts.parse("").number(Cores) == 0

expect [Cores, Audio, Assets, TextGlyphs, TextShaping, Saves, Pads, Rumble, TouchFirst, PointerLock, KeyLabels].map(name_of) == ["cores", "audio", "assets", "text-glyphs", "text-shaping", "saves", "pads", "rumble", "touch-first", "pointer-lock", "key-labels"]
