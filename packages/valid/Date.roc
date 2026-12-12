## A calendar day (valid's type): ISO `YYYY-MM-DD` as `<input type="date">` gives it.
Date := { year : U16, month : U8, day : U8 }.{
	from_str : Str -> Try(Date, [BadDate])
	from_str = |s|
		match s.split_on("-") {
			[y, m, d] => {
				year = U16.from_str(y) ? |_| BadDate
				month = U8.from_str(m) ? |_| BadDate
				day = U8.from_str(d) ? |_| BadDate
				if (y.count_utf8_bytes() == 4 and month >= 1 and month <= 12 and day >= 1 and day <= days(year, month)) Ok({ year, month, day }) else Err(BadDate)
			}
			_ => Err(BadDate)
		}

	to_str : Date -> Str
	to_str = |d| "${pad(d.year.to_u64(), 4)}-${pad(d.month.to_u64(), 2)}-${pad(d.day.to_u64(), 2)}"

	is_eq : _

	is_lt : Date, Date -> Bool
	is_lt = |a, b| (a.year, a.month, a.day) |> lt3((b.year, b.month, b.day))
}

lt3 : (U16, U8, U8), (U16, U8, U8) -> Bool
lt3 = |(y1, m1, d1), (y2, m2, d2)| y1 < y2 or (y1 == y2 and (m1 < m2 or (m1 == m2 and d1 < d2)))

days : U16, U8 -> U8
days = |y, m|
	if m == 2 {
		if ((y % 4 == 0 and y % 100 != 0) or y % 400 == 0) 29 else 28
	} else if m == 4 or m == 6 or m == 9 or m == 11 {
		30
	} else {
		31
	}

pad : U64, U64 -> Str
pad = |n, w| {
	s = n.to_str()
	Str.repeat("0", w - s.count_utf8_bytes().min(w)).concat(s)
}
