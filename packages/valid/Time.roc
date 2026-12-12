## A time of day: ISO `HH:MM` or `HH:MM:SS` as `<input type="time">` gives it.
Time := { hour : U8, minute : U8, second : U8 }.{

	## `HH:MM` or `HH:MM:SS`; any other text is `BadTime`.
	from_str : Str -> Try(Time, [BadTime])
	from_str = |s|
		match s.split_on(":") {
			[h, m] => make(h, m, "0")
			[h, m, sec] => make(h, m, sec)
			_ => Err(BadTime)
		}

	## `HH:MM`, or `HH:MM:SS` when the seconds are not 0 (what an input shows).
	to_str : Time -> Str
	to_str = |t|
		if t.second == 0 {
			"${pad(t.hour)}:${pad(t.minute)}"
		} else {
			"${pad(t.hour)}:${pad(t.minute)}:${pad(t.second)}"
		}

	is_eq : _

	is_lt : Time, Time -> Bool
	is_lt = |a, b| a.hour < b.hour or (a.hour == b.hour and (a.minute < b.minute or (a.minute == b.minute and a.second < b.second)))
}

make : Str, Str, Str -> Try(Time, [BadTime])
make = |h, m, s| {
	hour = U8.from_str(h) ? |_| BadTime
	minute = U8.from_str(m) ? |_| BadTime
	second = U8.from_str(s) ? |_| BadTime
	if (h.count_utf8_bytes() == 2 and m.count_utf8_bytes() == 2 and hour < 24 and minute < 60 and second < 60) Ok({ hour, minute, second }) else Err(BadTime)
}

pad : U8 -> Str
pad = |n| if (n < 10) "0${n.to_str()}" else n.to_str()
