## The text of an animation spec that every engine shares (docs/ANIMATION_ENGINES.md 2.1, 6.1):
## the wire grammar `kind (name=value)* [always] [global]`, the encoding of a value, the timing
## fields, a frames body and the 26 samples of a `css(t, u)` function. Str only: each engine
## (`html.Anim`, later `dvui.Tween`) has its own nominal type on top of these calls.
AnimSpec :: [].{

	## The common fields of a spec: `duration=400 delay=0 easing=linear`. The easing loses the
	## spaces next to `,`, `(` and `)` (`cubic-bezier(0.33,1,0.68,1)`); any other space
	## (`linear(0, 0.25 50%, 1)`) is encoded, as a `%` is.
	timing : U64, U64, Str -> Str
	timing = |duration, delay, easing| "duration=${duration.to_str()} delay=${delay.to_str()} easing=${encode(tight(easing))}"

	## A CSS value without the spaces next to `,`, `(` and `)`, and one space between words.
	tight : Str -> Str
	tight = |s|
		s.split_on(" ").keep_if(|w| w != "").fold(
			"",
			|acc, w|
				if (acc == "" or acc.ends_with(",") or acc.ends_with("(") or w.starts_with(",") or w.starts_with(")")) "${acc}${w}"
				else "${acc} ${w}",
		)

	## CSS declarations in their short form: `name:value` joined by `;`, each value `tight`,
	## no empty declaration. `"transform: translate(0px, 20px); opacity: 0;"` is
	## `transform:translate(0px,20px);opacity:0`. A declaration with no `:` stays as it is.
	style : Str -> Str
	style = |s|
		Str.join_with(
			s.split_on(";").map(|d| d.trim()).keep_if(|d| d != "").map(
				|d|
					match d.split_first(":") {
						Ok({ before, after }) => "${before.trim()}:${tight(after.trim())}"
						Err(_) => d
					},
			),
			";",
		)

	## A `@keyframes` body from (t, declarations) pairs, t from 0 to 1 (`0.6` is `60%`). Not
	## encoded; the text of each body is as given.
	frames : List((Dec, Str)) -> Str
	frames = |fs| fs.fold("", |acc, (t, body)| "${acc}${num(t * 100)}%{${body}}")

	## The 26 samples of a `css(t, u)` function (`t` = 0, 0.04, ... 1; `u` is `1 - t`), the
	## Svelte contract for a curve that is not affine in `t`.
	sample : (Dec, Dec -> Str) -> List((Dec, Str))
	sample = |css| {
		var $out = []
		var $k = 0.0
		while $k <= 25 {
			t = $k * 0.04
			$out = $out.append((t, css(t, 1 - t)))
			$k = $k + 1
		}
		$out
	}

	## A number of a spec: no ".0" after a whole number (`20`, `0.5`, `-12.5`).
	num : Dec -> Str
	num = |d| d.to_str().drop_suffix(".0")

	## A value of a spec, so that it is one token (docs/ANIMATION_DESIGN.md 8.5.7): each ASCII
	## byte other than a letter, a digit and `-_.,()#/:;!{}*+` becomes `%XX` (upper-case hex),
	## so a space is `%20`, a `%` is `%25`, `"` is `%22`. Other bytes stay. The hosts decode every
	## value (`decodeURIComponent` on the web). Numbers and names do not change.
	encode : Str -> Str
	encode = |s|
		Str.from_utf8_lossy(
			s.to_utf8().fold(
				[],
				|acc, b|
					if (b >= 128 or keep(b)) acc.append(b)
					else acc.concat(['%', hex(b // 16), hex(b % 16)]),
			),
		)

	keep : U8 -> Bool
	keep = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or "-_.,()#/:;!{}*+".to_utf8().contains(b)

	hex : U8 -> U8
	hex = |d| if (d < 10) '0' + d else 'A' + d - 10

	## The inverse of `encode` (for tests; the hosts decode).
	decode : Str -> Str
	decode = |s| {
		bytes = s.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = bytes.get($i) ?? 0
			if b == '%' and $i + 2 < bytes.len() {
				$out = $out.append(unhex(bytes.get($i + 1) ?? 0) * 16 + unhex(bytes.get($i + 2) ?? 0))
				$i = $i + 3
			} else {
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	unhex : U8 -> U8
	unhex = |c| if (c >= 'a') c - 'a' + 10 else if (c >= 'A') c - 'A' + 10 else c - '0'

	## The spec with the token `always` (plays under reduced motion too), once. It comes before
	## `global`, which stays the last token (the engine reads `global` there).
	always : Str -> Str
	always = |spec|
		if (spec.contains(" always")) spec
		else if (spec.ends_with(" global")) "${spec.drop_suffix(" global")} always global"
		else "${spec} always"

	## The spec with the token `global` (also plays when a parent block mounts or goes), once,
	## as the last token.
	global : Str -> Str
	global = |spec| if (spec.ends_with(" global")) spec else "${spec} global"
}

# The encoding: special characters, the round trip, bytes over 127.
expect AnimSpec.encode("a: b; 50% (1, 2)") == "a:%20b;%2050%25%20(1,%202)"
expect AnimSpec.decode(AnimSpec.encode("a: b; 50% (1, 2)")) == "a: b; 50% (1, 2)"
expect AnimSpec.encode("\"<&>'=") == "%22%3C%26%3E%27%3D"
expect AnimSpec.decode(AnimSpec.encode("\"<&>'=\t%%20")) == "\"<&>'=\t%%20"
expect AnimSpec.encode("cubic-bezier(0.33,1,0.68,1)") == "cubic-bezier(0.33,1,0.68,1)"
expect AnimSpec.encode("-_.,()#/:;!{}*+azAZ09") == "-_.,()#/:;!{}*+azAZ09"
expect AnimSpec.encode("a b\nc") == "a%20b%0Ac"
expect AnimSpec.decode(AnimSpec.encode("é ü")) == "é ü"
expect AnimSpec.decode("a%3a%3Ab") == "a::b"
expect AnimSpec.decode(AnimSpec.encode("translate(calc(var(--boink-dx) * 0.5), 0px) scale(1)")) == "translate(calc(var(--boink-dx) * 0.5), 0px) scale(1)"

# Timing, tight values, declarations, numbers.
expect AnimSpec.timing(200, 50, "cubic-bezier(0.2, 0, 0, 1)") == "duration=200 delay=50 easing=cubic-bezier(0.2,0,0,1)"
expect AnimSpec.timing(400, 0, "linear(0, 0.25 50%, 1)") == "duration=400 delay=0 easing=linear(0,0.25%2050%25,1)"
expect AnimSpec.tight(" cubic-bezier( 0.2 , 0, 0,1 ) ") == "cubic-bezier(0.2,0,0,1)"
expect AnimSpec.style("transform: translate(0px, 20px); opacity: 0;") == "transform:translate(0px,20px);opacity:0"
expect AnimSpec.style(" width : calc(var(--boink-m-width) * 0.5) ;; x") == "width:calc(var(--boink-m-width) * 0.5);x"
expect AnimSpec.num(20) == "20"
expect AnimSpec.num(-12.5) == "-12.5"
expect AnimSpec.num(0.04 * 100) == "4"

# Frames and samples.
expect AnimSpec.frames([(0, "opacity:0"), (0.6, "opacity:0.8"), (1, "opacity:1")]) == "0%{opacity:0}60%{opacity:0.8}100%{opacity:1}"
expect AnimSpec.sample(|t, _u| AnimSpec.num(t)).len() == 26
expect AnimSpec.frames(AnimSpec.sample(|t, u| "a: ${t.to_str()}; b: ${u.to_str()}")).starts_with("0%{a: 0.0; b: 1.0}4%{a: 0.04; b: 0.96}8%{")
expect AnimSpec.frames(AnimSpec.sample(|t, _u| "a: ${t.to_str()}")).ends_with("96%{a: 0.96}100%{a: 1.0}")

# `always` before `global`, each once, in any order.
expect AnimSpec.always("fade") == "fade always"
expect AnimSpec.always(AnimSpec.global("fade")) == "fade always global"
expect AnimSpec.global(AnimSpec.always("fade")) == "fade always global"
expect AnimSpec.always(AnimSpec.global(AnimSpec.always("fade"))) == "fade always global"
expect AnimSpec.global(AnimSpec.global("fade")) == "fade global"
