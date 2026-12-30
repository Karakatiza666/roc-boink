import Io

## The formats that the user set on the system: numbers, sizes, dates and times. The host
## only reports them (kind 200); core formats in pure Roc, so a view, a job and an `expect`
## can format with no host call.
##
## ```roc
## region = Region.current!(io)
## Region.bytes(region, file.size)          # "1,2 MB"
## Region.number(region, 1234.567, 2)       # "1.234,57"
## ```
##
## The wire of a host (`of_text`) is one `key\tvalue` line for each fact. A list has a tab
## between its items. A key that is absent keeps the value of `Region.default`.
##
## | Key | Value |
## |---|---|
## | `id` | The name of the region, for example `de_DE` |
## | `decimal`, `group`, `minus` | The signs of a number. `group` can be empty |
## | `grouping` | The size of the group at the decimal sign, then of the groups before it when different: `3` or `3;2`. `0` for no groups |
## | `percent` | A percentage, with `#` for the number: `#%`, `# %`, `%#` |
## | `date_short`, `date_medium`, `time` | Patterns (below) |
## | `am`, `pm` | The words of a 12 hour clock |
## | `months`, `months_short` | 12 names, January first |
## | `weekdays_short` | 7 names, Monday first |
## | `first_weekday` | The first day of the week: 1 (Monday) to 7 (Sunday) |
## | `offset_min` | Minutes that local time is ahead of UTC |
##
## A pattern is a subset of the Unicode date patterns: `y`, `yy`, `yyyy`, `M`, `MM`, `MMM`,
## `MMMM`, `d`, `dd` and `EEE` in a date, `h`, `hh`, `H`, `HH`, `m`, `mm` and `a` in a time,
## text between `'` signs, and any character that is not an ASCII letter. A date or a time
## whose pattern core cannot read has the ISO form.
Region :: {
	id : Str,
	decimal : Str,
	group : Str,
	grouping : { primary : U64, secondary : U64 },
	minus : Str,
	percent : Str,
	date_short : Str,
	date_medium : Str,
	time : Str,
	am : Str,
	pm : Str,
	months : List(Str),
	months_short : List(Str),
	weekdays_short : List(Str),
	first_weekday : U8,
	offset_min : I64,
}.{

	## The ISO forms: 2028-05-03, 14:30 and 1234567.89, with no groups, in UTC. Its id is
	## `und`.
	default : Region
	default = {
		id: "und",
		decimal: ".",
		group: "",
		grouping: { primary: 3, secondary: 3 },
		minus: "-",
		percent: "#%",
		date_short: "yyyy-MM-dd",
		date_medium: "yyyy-MM-dd",
		time: "HH:mm",
		am: "AM",
		pm: "PM",
		months: [],
		months_short: [],
		weekdays_short: [],
		first_weekday: 1,
		offset_min: 0,
	}

	## The region from the lines of a host (the wire above). For platforms.
	of_text : Str -> Region
	of_text = |text| text.split_on("\n").fold(Region.default, add_line)

	## The name of the region, for example `de_DE`.
	id : Region -> Str
	id = |r| r.id

	## The first day of the week in a calendar: 1 (Monday) to 7 (Sunday).
	first_weekday : Region -> U8
	first_weekday = |r| r.first_weekday

	## A whole number with the group signs: `1.234.567`.
	integer : Region, I64 -> Str
	integer = |r, n| {
		text = n.to_str()
		digits = text.drop_prefix("-")
		sign = if (n < 0) r.minus else ""
		"${sign}${grouped(r, digits.to_utf8())}"
	}

	## A number with `decimals` digits after the decimal sign: `1.234,57`. A half goes away
	## from zero, as the number is written (1.005 gives 1.01). NaN is `NaN`, and an infinite
	## number is `∞`. `decimals` above 20 count as 20.
	number : Region, F64, U8 -> Str
	number = |r, x, decimals| float_text(r, x, 0, decimals)

	## A fraction as a percentage: 0.256 with no decimals is `26%` or `26 %`.
	percent : Region, F64, U8 -> Str
	percent = |r, x, decimals| r.percent.replace_each("#", float_text(r, x, 2, decimals))

	## A size in bytes, in powers of 1000 as the Finder: `999 bytes`, `12 KB`, `1,2 MB`,
	## `3,47 GB`. The unit names are the same in every region.
	bytes : Region, U64 -> Str
	bytes = |r, n| {
		if n == 1 {
			return "1 byte"
		}
		if n < 1000 {
			return "${n.to_str()} bytes"
		}
		size_text(r, n.to_str().to_utf8(), 1)
	}

	## A date in the short or medium form of the region.
	date : Region, { year : I64, month : U8, day : U8 }, [Short, Medium] -> Str
	date = |r, d, length| {
		pattern = match length {
			Short => r.date_short
			Medium => r.date_medium
		}
		render(pattern, |letter, count| date_field(r, d, letter, count)) ?? iso_date(d)
	}

	## A time of day in the form of the region: `14:30` or `2:30 PM`.
	time : Region, { hour : U8, minute : U8 } -> Str
	time = |r, t|
		render(r.time, |letter, count| time_field(r, t, letter, count)) ?? "${two(t.hour)}:${two(t.minute)}"

	## The local date and time of `epoch_ms`, a time in milliseconds since 1970-01-01 UTC.
	## `weekday` is 1 (Monday) to 7 (Sunday). The offset is the one that the host gave for
	## now, so a time on the other side of a change of daylight saving is one hour off.
	local : Region, I64 -> { year : I64, month : U8, day : U8, hour : U8, minute : U8, second : U8, weekday : U8 }
	local = |r, epoch_ms| {
		seconds = floor_div(epoch_ms, 1000) + r.offset_min * 60
		days = floor_div(seconds, 86400)
		in_day = seconds - days * 86400
		{ year, month, day } = civil_of_days(days)
		{
			year,
			month,
			day,
			hour: (in_day // 3600).to_u8_wrap(),
			minute: (in_day // 60 % 60).to_u8_wrap(),
			second: (in_day % 60).to_u8_wrap(),
			weekday: weekday_of_days(days),
		}
	}

	## The region now. `Region.default` on a host that does not report one.
	current! : Io(s) => Region
	current! = |io| of_answer(io.op!(200, 0, mark, []))
}

# The text of kind 200: `boink build` gives a site region.js only when its wasm holds it (site.zig
# `region_mark`; the SUB kind of `<boink:region>` is the same text).
mark : Str
mark = "boink:core.Region"

of_answer : Io.Answer -> Region
of_answer = |a| if (a.status == 200) Region.of_text(a.text) else Region.default

# ------------------------------------------------------------ the wire

# A line with no tab, an unknown key or a value that is not valid changes nothing.
add_line : Region, Str -> Region
add_line = |r, line| {
	{ before: key, after: value } = line.split_first("\t") ?? { before: "", after: "" }
	match key {
		"id" => { ..r, id: value }
		"decimal" => { ..r, decimal: value }
		"group" => { ..r, group: value }
		"grouping" => { ..r, grouping: grouping_of(value) ?? r.grouping }
		"minus" => { ..r, minus: value }
		"percent" => if (value.contains("#")) { ..r, percent: value } else r
		"date_short" => { ..r, date_short: value }
		"date_medium" => { ..r, date_medium: value }
		"time" => { ..r, time: value }
		"am" => { ..r, am: value }
		"pm" => { ..r, pm: value }
		"months" => { ..r, months: value.split_on("\t") }
		"months_short" => { ..r, months_short: value.split_on("\t") }
		"weekdays_short" => { ..r, weekdays_short: value.split_on("\t") }
		"first_weekday" =>
			match U8.from_str(value) {
				Ok(day) if day >= 1 and day <= 7 => { ..r, first_weekday: day }
				_ => r
			}
		"offset_min" =>
			match I64.from_str(value) {
				Ok(minutes) if minutes >= -1440 and minutes <= 1440 => { ..r, offset_min: minutes }
				_ => r
			}
		_ => r
	}
}

grouping_of : Str -> Try({ primary : U64, secondary : U64 }, [BadGrouping])
grouping_of = |value| {
	sizes = value.split_on(";")
	primary = U64.from_str(sizes.first() ?? "").map_err(|_| BadGrouping)?
	secondary = match sizes.get(1) {
		Ok(text) => U64.from_str(text).map_err(|_| BadGrouping)?
		Err(_) => primary
	}
	Ok({ primary, secondary })
}

# ------------------------------------------------------------ numbers

# The ASCII digits of a whole number with the group signs of the region.
grouped : Region, List(U8) -> Str
grouped = |r, digits| {
	{ primary, secondary } = r.grouping
	if primary == 0 or digits.len() <= primary {
		return Str.from_utf8_lossy(digits)
	}
	var $rest = digits.take_first(digits.len() - primary)
	var $groups = Str.from_utf8_lossy(digits.drop_first(digits.len() - primary))
	while !$rest.is_empty() {
		size = if (secondary == 0 or secondary > $rest.len()) $rest.len() else secondary
		group = Str.from_utf8_lossy($rest.drop_first($rest.len() - size))
		$groups = "${group}${r.group}${$groups}"
		$rest = $rest.take_first($rest.len() - size)
	}
	$groups
}

# `x` times 10 to the power `shift`, with `decimals` digits after the decimal sign. The
# shift moves the point in the written digits, so it adds no rounding error.
float_text : Region, F64, I64, U8 -> Str
float_text = |r, x, shift, decimals| {
	written = x.to_str()
	if written == "nan" {
		return "NaN"
	}
	is_negative = written.starts_with("-")
	magnitude = written.drop_prefix("-")
	if magnitude == "inf" {
		return if (is_negative) "${r.minus}∞" else "∞"
	}
	# `magnitude` is `123.45` or `1.5e-7`.
	{ before: mantissa, after: exponent } = magnitude.split_first("e") ?? { before: magnitude, after: "0" }
	{ before: whole, after: fraction } = mantissa.split_first(".") ?? { before: mantissa, after: "" }
	point = whole.count_utf8_bytes().to_i64_wrap() + (I64.from_str(exponent) ?? 0) + shift
	places = if (decimals > 20) 20 else decimals.to_u64()
	rounded = round_digits(whole.concat(fraction).to_utf8(), point, places)
	sign = if (is_negative and !is_zero(rounded)) r.minus else ""
	"${sign}${join_parts(r, rounded)}"
}

# Round the number 0.`digits` times 10 to the power `point` to `places` decimals, a half
# up. `whole` has no leading zero but for a single `0`; `fraction` has `places` digits.
round_digits : List(U8), I64, U64 -> { whole : List(U8), fraction : List(U8) }
round_digits = |digits, point, places| {
	# The count of digits of `digits` that stay, zeros included.
	kept_len = point + places.to_i64_wrap()
	kept = if kept_len <= 0 {
		[]
	} else {
		len = kept_len.to_u64_wrap()
		if len <= digits.len() {
			digits.take_first(len)
		} else {
			digits.concat(List.repeat('0', len - digits.len()))
		}
	}
	is_half_or_more = kept_len >= 0 and (digits.get(kept_len.to_u64_wrap()) ?? '0') >= '5'
	rounded = if (is_half_or_more) plus_one(kept) else kept

	padded = if rounded.len() > places {
		rounded
	} else {
		List.repeat('0', places + 1 - rounded.len()).concat(rounded)
	}
	whole_len = padded.len() - places
	var $whole = padded.take_first(whole_len)
	while $whole.len() > 1 and ($whole.first() ?? '0') == '0' {
		$whole = $whole.drop_first(1)
	}
	{ whole: $whole, fraction: padded.drop_first(whole_len) }
}

plus_one : List(U8) -> List(U8)
plus_one = |digits|
	match digits.last() {
		Err(_) => ['1']
		Ok('9') => plus_one(digits.drop_last(1)).append('0')
		Ok(d) => digits.drop_last(1).append(d + 1)
	}

is_zero : { whole : List(U8), fraction : List(U8) } -> Bool
is_zero = |n| n.whole.all(|d| d == '0') and n.fraction.all(|d| d == '0')

join_parts : Region, { whole : List(U8), fraction : List(U8) } -> Str
join_parts = |r, n|
	if n.fraction.is_empty() {
		grouped(r, n.whole)
	} else {
		"${grouped(r, n.whole)}${r.decimal}${Str.from_utf8_lossy(n.fraction)}"
	}

# A count of at least 1000 bytes, in the unit number `unit` (1 is KB) or a larger one
# when the rounded value reaches 1000.
size_text : Region, List(U8), U64 -> Str
size_text = |r, digits, unit| {
	places = match unit {
		1 => 0
		2 => 1
		_ => 2
	}
	rounded = round_digits(digits, digits.len().to_i64_wrap() - 3 * unit.to_i64_wrap(), places)
	# U64 ends in the exabytes, the last unit.
	if rounded.whole.len() > 3 and unit < 6 {
		return size_text(r, digits, unit + 1)
	}
	var $fraction = rounded.fraction
	while ($fraction.last() ?? '1') == '0' {
		$fraction = $fraction.drop_last(1)
	}
	name = ["KB", "MB", "GB", "TB", "PB", "EB"].get(unit - 1) ?? ""
	"${join_parts(r, { whole: rounded.whole, fraction: $fraction })} ${name}"
}

# ------------------------------------------------------------ dates and times

# The text of `pattern`, with `field` for each run of one ASCII letter.
render : Str, (U8, U64 -> Try(Str, [BadPattern])) -> Try(Str, [BadPattern])
render = |pattern, field| {
	chars = pattern.to_utf8()
	var $out = []
	var $at = 0
	var $is_quoted = Bool.False
	while $at < chars.len() {
		c = chars.get($at) ?? 0
		if c == '\'' {
			# Two quote signs are one quote sign, inside quoted text and outside it.
			if (chars.get($at + 1) ?? 0) == '\'' {
				$out = $out.append('\'')
				$at = $at + 2
			} else {
				$is_quoted = !$is_quoted
				$at = $at + 1
			}
		} else if !$is_quoted and is_letter(c) {
			var $count = 1
			while (chars.get($at + $count) ?? 0) == c {
				$count = $count + 1
			}
			$out = $out.concat(field(c, $count)?.to_utf8())
			$at = $at + $count
		} else {
			$out = $out.append(c)
			$at = $at + 1
		}
	}
	if $is_quoted {
		Err(BadPattern)
	} else {
		Ok(Str.from_utf8_lossy($out))
	}
}

is_letter : U8 -> Bool
is_letter = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z')

date_field : Region, { year : I64, month : U8, day : U8 }, U8, U64 -> Try(Str, [BadPattern])
date_field = |r, d, letter, count|
	match (letter, count) {
		('y', 1) => Ok(d.year.to_str())
		('y', 2) => Ok(two((d.year % 100).to_u8_wrap()))
		('y', 4) => Ok(four(d.year))
		('M', 1) => Ok(d.month.to_str())
		('M', 2) => Ok(two(d.month))
		('M', 3) => month_name(r.months_short, d.month)
		('M', 4) => month_name(r.months, d.month)
		('d', 1) => Ok(d.day.to_str())
		('d', 2) => Ok(two(d.day))
		('E', 3) => {
			# A day that the month does not have has no weekday.
			days = days_of_civil(d)
			if civil_of_days(days) != d {
				return Err(BadPattern)
			}
			r.weekdays_short.get(weekday_of_days(days).to_u64() - 1).map_err(|_| BadPattern)
		}
		_ => Err(BadPattern)
	}

month_name : List(Str), U8 -> Try(Str, [BadPattern])
month_name = |names, month|
	if (month == 0) Err(BadPattern) else names.get(month.to_u64() - 1).map_err(|_| BadPattern)

time_field : Region, { hour : U8, minute : U8 }, U8, U64 -> Try(Str, [BadPattern])
time_field = |r, t, letter, count| {
	# The hour of a 12 hour clock: 12, 1, ..., 11.
	half_day_hour = if (t.hour % 12 == 0) 12 else t.hour % 12
	match (letter, count) {
		('h', 1) => Ok(half_day_hour.to_str())
		('h', 2) => Ok(two(half_day_hour))
		('H', 1) => Ok(t.hour.to_str())
		('H', 2) => Ok(two(t.hour))
		('m', 1) => Ok(t.minute.to_str())
		('m', 2) => Ok(two(t.minute))
		('a', 1) => Ok(if (t.hour < 12) r.am else r.pm)
		_ => Err(BadPattern)
	}
}

iso_date : { year : I64, month : U8, day : U8 } -> Str
iso_date = |d| "${four(d.year)}-${two(d.month)}-${two(d.day)}"

two : U8 -> Str
two = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

four : I64 -> Str
four = |year| {
	text = year.to_str()
	if year >= 0 and year < 1000 {
		"${"0".repeat(4 - text.count_utf8_bytes())}${text}"
	} else {
		text
	}
}

# The quotient rounded down, for a positive `divisor`.
floor_div : I64, I64 -> I64
floor_div = |n, divisor| if (n % divisor < 0) n // divisor - 1 else n // divisor

# 1 (Monday) to 7 (Sunday). Day 0, 1970-01-01, was a Thursday.
weekday_of_days : I64 -> U8
weekday_of_days = |days| (days + 3 - floor_div(days + 3, 7) * 7 + 1).to_u8_wrap()

# The date that is `days` after 1970-01-01, in the Gregorian calendar. This and
# `days_of_civil` are the algorithms of Howard Hinnant, "chrono-Compatible Low-Level Date
# Algorithms": they count years from March, in eras of 400 years (146097 days).
civil_of_days : I64 -> { year : I64, month : U8, day : U8 }
civil_of_days = |days| {
	from_march_0000 = days + 719468
	era = floor_div(from_march_0000, 146097)
	day_of_era = from_march_0000 - era * 146097
	year_of_era = (day_of_era - day_of_era // 1460 + day_of_era // 36524 - day_of_era // 146096) // 365
	day_of_year = day_of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
	march_month = (5 * day_of_year + 2) // 153
	day = day_of_year - (153 * march_month + 2) // 5 + 1
	month = if (march_month < 10) march_month + 3 else march_month - 9
	year = year_of_era + era * 400 + (if (month <= 2) 1 else 0)
	{ year, month: month.to_u8_wrap(), day: day.to_u8_wrap() }
}

days_of_civil : { year : I64, month : U8, day : U8 } -> I64
days_of_civil = |d| {
	month = d.month.to_i64()
	year = if (month <= 2) d.year - 1 else d.year
	era = floor_div(year, 400)
	year_of_era = year - era * 400
	march_month = if (month > 2) month - 3 else month + 9
	day_of_year = (153 * march_month + 2) // 5 + d.day.to_i64() - 1
	day_of_era = year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + day_of_year
	era * 146097 + day_of_era - 719468
}

# ------------------------------------------------------------ tests

english_months : Str
english_months = "months\tJanuary\tFebruary\tMarch\tApril\tMay\tJune\tJuly\tAugust\tSeptember\tOctober\tNovember\tDecember\nmonths_short\tJan\tFeb\tMar\tApr\tMay\tJun\tJul\tAug\tSep\tOct\tNov\tDec\nweekdays_short\tMon\tTue\tWed\tThu\tFri\tSat\tSun"

en_us : Region
en_us = Region.of_text("id\ten_US\ndecimal\t.\ngroup\t,\ngrouping\t3\npercent\t#%\ndate_short\tM/d/yy\ndate_medium\tMMM d, y\ntime\th:mm a\nam\tAM\npm\tPM\nfirst_weekday\t7\noffset_min\t-300\n${english_months}")

de_de : Region
de_de = Region.of_text("id\tde_DE\ndecimal\t,\ngroup\t.\ngrouping\t3\npercent\t#\u(a0)%\ndate_short\tdd.MM.yy\ndate_medium\tdd.MM.y\ntime\tHH:mm\noffset_min\t60")

fr_fr : Region
fr_fr = Region.of_text("id\tfr_FR\ndecimal\t,\ngroup\t\u(202f)\ngrouping\t3\npercent\t#\u(202f)%\ndate_short\tdd/MM/y\ndate_medium\td MMM y\ntime\tHH:mm\nmonths_short\tjanv.\tfévr.\tmars\tavr.\tmai\tjuin\tjuil.\taoût\tsept.\toct.\tnov.\tdéc.")

hi_in : Region
hi_in = Region.of_text("id\thi_IN\ndecimal\t.\ngroup\t,\ngrouping\t3;2\ndate_short\td/M/yy\ntime\th:mm a\nam\tam\npm\tpm\noffset_min\t330")

ja_jp : Region
ja_jp = Region.of_text("id\tja_JP\ndecimal\t.\ngroup\t,\ngrouping\t3\ndate_short\ty/MM/dd\ndate_medium\ty年M月d日(EEE)\ntime\tH:mm\nweekdays_short\t月\t火\t水\t木\t金\t土\t日\noffset_min\t540")

may_3 : { year : I64, month : U8, day : U8 }
may_3 = { year: 2028, month: 5, day: 3 }

# Ids and the first day of the week.
expect [en_us, de_de, fr_fr, hi_in, ja_jp].map(Region.id) == ["en_US", "de_DE", "fr_FR", "hi_IN", "ja_JP"]
expect Region.first_weekday(en_us) == 7 and Region.first_weekday(de_de) == 1

# Groups, also 3;2, and the ends of I64.
expect Region.integer(en_us, 1234567) == "1,234,567"
expect Region.integer(de_de, -1234567) == "-1.234.567"
expect Region.integer(fr_fr, 1234567) == "1\u(202f)234\u(202f)567"
expect Region.integer(hi_in, 123456789) == "12,34,56,789"
expect [0, 999, 1000, 100000].map(|n| Region.integer(hi_in, n)) == ["0", "999", "1,000", "1,00,000"]
expect Region.integer(Region.default, 1234567) == "1234567"
expect Region.integer(en_us, -9223372036854775808) == "-9,223,372,036,854,775,808"

# Decimals: a half goes away from zero, a carry adds a digit, no `-0`.
expect Region.number(de_de, 1234.567, 2) == "1.234,57"
expect Region.number(en_us, 1.005, 2) == "1.01"
expect Region.number(en_us, -999.995, 2) == "-1,000.00"
expect Region.number(en_us, -0.004, 2) == "0.00"
expect Region.number(en_us, -0.005, 2) == "-0.01"
expect Region.number(en_us, 0.5, 0) == "1"
expect Region.number(en_us, 1.5e-7, 2) == "0.00"
expect Region.number(en_us, 1.0e21, 0) == "1,000,000,000,000,000,000,000"
expect Region.number(hi_in, -1234567.5, 1) == "-12,34,567.5"
expect Region.number(Region.default, 1234567.89, 2) == "1234567.89"
expect Region.number(de_de, 0.0 / 0.0, 2) == "NaN"
expect Region.number(de_de, -1.0 / 0.0, 2) == "-∞"
expect Region.number(Region.of_text("minus\t−"), -1.0, 0) == "−1"

expect Region.percent(en_us, 0.256, 0) == "26%"
expect Region.percent(de_de, 0.1235, 1) == "12,4\u(a0)%"
expect Region.percent(fr_fr, -12.5, 0) == "-1\u(202f)250\u(202f)%"
expect Region.percent(Region.of_text("percent\t%#"), 0.5, 0) == "%50"

# Sizes: each unit, a rounded value of 1000 takes the next unit, the largest U64.
expect [0, 1, 2, 999].map(|n| Region.bytes(en_us, n)) == ["0 bytes", "1 byte", "2 bytes", "999 bytes"]
expect [1000, 1500, 999499, 999500].map(|n| Region.bytes(en_us, n)) == ["1 KB", "2 KB", "999 KB", "1 MB"]
expect Region.bytes(de_de, 1234567) == "1,2 MB"
expect Region.bytes(en_us, 999950000) == "1 GB"
expect Region.bytes(fr_fr, 3470000000) == "3,47 GB"
expect Region.bytes(en_us, 2500000000000000) == "2.5 PB"
expect Region.bytes(en_us, 18446744073709551615) == "18.45 EB"

expect Region.date(en_us, may_3, Short) == "5/3/28"
expect Region.date(en_us, may_3, Medium) == "May 3, 2028"
expect Region.date(de_de, may_3, Short) == "03.05.28"
expect Region.date(de_de, may_3, Medium) == "03.05.2028"
expect Region.date(fr_fr, { year: 2028, month: 8, day: 3 }, Medium) == "3 août 2028"
expect Region.date(hi_in, may_3, Short) == "3/5/28"
expect Region.date(ja_jp, may_3, Short) == "2028/05/03"
expect Region.date(ja_jp, may_3, Medium) == "2028年5月3日(水)"
expect Region.date(Region.default, { year: 33, month: 1, day: 9 }, Medium) == "0033-01-09"

expect Region.time(en_us, { hour: 14, minute: 5 }) == "2:05 PM"
expect Region.time(en_us, { hour: 0, minute: 0 }) == "12:00 AM"
expect Region.time(en_us, { hour: 12, minute: 30 }) == "12:30 PM"
expect Region.time(de_de, { hour: 9, minute: 5 }) == "09:05"
expect Region.time(hi_in, { hour: 23, minute: 59 }) == "11:59 pm"
expect Region.time(ja_jp, { hour: 9, minute: 5 }) == "9:05"

# Quoted text and the full month name.
expect Region.date(Region.of_text("${english_months}\ndate_short\td 'de' MMMM '' yyyy"), may_3, Short) == "3 de May ' 2028"
expect Region.time(Region.of_text("time\tH 'o''clock'"), { hour: 7, minute: 0 }) == "7 o'clock"

# A pattern that core cannot read gives the ISO form: an unknown letter or length, an open
# quote, a time field in a date, a name that the region lacks, a month out of range.
expect ["G y", "yyy", "ddd", "EEEE", "d 'x", "HH:mm"].all(|p| Region.date(Region.of_text("${english_months}\ndate_short\t${p}"), may_3, Short) == "2028-05-03")
expect Region.date(Region.of_text("date_short\td MMM y"), may_3, Short) == "2028-05-03"
expect Region.date(en_us, { year: 2028, month: 13, day: 1 }, Medium) == "2028-13-01"
expect Region.date(ja_jp, { year: 2027, month: 2, day: 29 }, Medium) == "2027-02-29"
expect Region.time(Region.of_text("time\tHH:mm:ss"), { hour: 7, minute: 3 }) == "07:03"

# Local time: the offset moves the date, before and after 1970.
expect Region.local(Region.default, 0) == { year: 1970, month: 1, day: 1, hour: 0, minute: 0, second: 0, weekday: 4 }
expect Region.local(Region.default, -1) == { year: 1969, month: 12, day: 31, hour: 23, minute: 59, second: 59, weekday: 3 }
expect Region.local(en_us, 0) == { year: 1969, month: 12, day: 31, hour: 19, minute: 0, second: 0, weekday: 3 }
expect Region.local(ja_jp, 1835362800000) == { year: 2028, month: 2, day: 29, hour: 0, minute: 0, second: 0, weekday: 2 }
expect Region.local(hi_in, 946684799999) == { year: 2000, month: 1, day: 1, hour: 5, minute: 29, second: 59, weekday: 6 }

# The wire and the answer of kind 200: a bad value keeps the default, a refusal is the default.
expect {
	r = Region.of_text("grouping\t3;x\nfirst_weekday\t8\noffset_min\t9999\npercent\tpercent\nnonsense\nfuture_key\t1")
	Region.integer(r, 1234) == "1234" and Region.first_weekday(r) == 1 and Region.local(r, 0).hour == 0 and Region.percent(r, 1.0, 0) == "100%"
}
expect Region.integer(Region.of_text("group\t,\ngrouping\t0"), 1234567) == "1234567"
expect Region.id(of_answer({ status: 200, num: 0, text: "id\tde_DE", body: [] })) == "de_DE"
expect Region.id(of_answer({ status: 3, num: 0, text: "region: not on this host", body: [] })) == "und"
