Price := [].{

	## A price in cents as text: 250 is "2.50".
	show : U64 -> Str
	show = |cents| {
		rest = cents % 100
		pad = if (rest < 10) "0" else ""
		"${(cents // 100).to_str()}.${pad}${rest.to_str()}"
	}
}

expect Price.show(250) == "2.50"
expect Price.show(1005) == "10.05"
