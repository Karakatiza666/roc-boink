Big :: [].{
	big : U64, U64 -> U64
	big = |n, x|
		if n == 0 {
			x
		} else {
			r = (x.times_wrap(3), x.times_wrap(4), x.times_wrap(5), x.times_wrap(6), x.times_wrap(7), x.times_wrap(8), x.times_wrap(9), x.times_wrap(10))
			below = big(n - 1, x.plus_wrap(1))
			[r.0, r.1, r.2, r.3, r.4, r.5, r.6, r.7].fold(below, |acc, v| acc.bitwise_xor(v))
		}
}
