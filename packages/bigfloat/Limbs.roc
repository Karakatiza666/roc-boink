## Unsigned integers of any size as `List(U64)`, least significant limb first (internal).
## Every function appends to a new list, so no list is copied while it is written.
Limbs :: [].{

	## Without the zero limbs at the top.
	trim : List(U64) -> List(U64)
	trim = |a| {
		var $n = a.len()
		while $n > 0 and at(a, $n - 1) == 0 {
			$n = $n - 1
		}
		a.take_first($n)
	}

	## Limb `i`, 0 beyond the end.
	at : List(U64), U64 -> U64
	at = |a, i| List.get(a, i) ?? 0

	## Number of bits, 0 for zero.
	bit_len : List(U64) -> U64
	bit_len = |a| {
		var $n = a.len()
		while $n > 0 and at(a, $n - 1) == 0 {
			$n = $n - 1
		}
		if ($n == 0) 0 else 64 * $n - at(a, $n - 1).count_leading_zero_bits().to_u64()
	}

	## Bit `i`.
	bit : List(U64), U64 -> Bool
	bit = |a, i| at(a, i.div_trunc_by(64)).shr_zf_wrap(i.rem_by(64).to_u8_wrap()).bitwise_and(1) == 1

	## Is any of the `n` lowest bits set?
	any_below : List(U64), U64 -> Bool
	any_below = |a, n| {
		whole = n.div_trunc_by(64)
		var $found = Bool.False
		var $i = 0.U64
		while !$found and $i < whole and $i < a.len() {
			$found = at(a, $i) != 0
			$i = $i + 1
		}
		rest = n.rem_by(64)
		$found or (rest > 0 and at(a, whole).shl_wrap((64 - rest).to_u8_wrap()) != 0)
	}

	shl : List(U64), U64 -> List(U64)
	shl = |a, n| {
		words = n.div_trunc_by(64)
		bits = n.rem_by(64).to_u8_wrap()
		var $out = List.with_capacity(a.len() + words + 1)
		for _ in 0.U64..<words {
			$out = $out.append(0)
		}
		if bits == 0 {
			for x in a {
				$out = $out.append(x)
			}
		} else {
			var $carry = 0.U64
			for x in a {
				$out = $out.append(x.shl_wrap(bits).bitwise_or($carry))
				$carry = x.shr_zf_wrap(64 - bits)
			}
			$out = $out.append($carry)
		}
		$out
	}

	shr : List(U64), U64 -> List(U64)
	shr = |a, n| {
		words = n.div_trunc_by(64)
		bits = n.rem_by(64).to_u8_wrap()
		count = if (a.len() > words) a.len() - words else 0
		var $out = List.with_capacity(count)
		for i in 0.U64..<count {
			low = at(a, i + words).shr_zf_wrap(bits)
			high = if (bits == 0) 0 else at(a, i + words + 1).shl_wrap(64 - bits)
			$out = $out.append(low.bitwise_or(high))
		}
		$out
	}

	add : List(U64), List(U64) -> List(U64)
	add = |a, b| {
		n = a.len().max(b.len())
		var $out = List.with_capacity(n + 1)
		var $carry = 0.U64
		for i in 0.U64..<n {
			sum = at(a, i).to_u128() + at(b, i).to_u128() + $carry.to_u128()
			$out = $out.append(sum.to_u64_wrap())
			$carry = sum.shr_zf_wrap(64).to_u64_wrap()
		}
		if ($carry == 0) $out else $out.append($carry)
	}

	## `a - b`, where `a >= b`.
	sub : List(U64), List(U64) -> List(U64)
	sub = |a, b| {
		var $out = List.with_capacity(a.len())
		var $borrow = 0.U64
		for i in 0.U64..<a.len() {
			x = at(a, i)
			y = at(b, i)
			$out = $out.append(x.minus_wrap(y).minus_wrap($borrow))
			$borrow = if (x < y or (x == y and $borrow == 1)) 1 else 0
		}
		$out
	}

	## `Before` when `a < b`.
	order : List(U64), List(U64) -> [Before, Same, After]
	order = |a, b| {
		var $i = a.len().max(b.len())
		var $result = Same
		while $i > 0 and $result == Same {
			$i = $i - 1
			$result = at(a, $i).order_relative_to(at(b, $i))
		}
		$result
	}

	## Schoolbook product by columns; a column sum has 192 bits.
	mul : List(U64), List(U64) -> List(U64)
	mul = |a, b| {
		la = a.len()
		lb = b.len()
		if la == 0 or lb == 0 {
			[]
		} else {
			var $out = List.with_capacity(la + lb)
			var $low = 0.U128
			var $high = 0.U64
			for k in 0.U64..<(la + lb - 1) {
				var $i = if (k < lb) 0 else k - lb + 1
				end = if (k < la) k + 1 else la
				while $i < end {
					p = at(a, $i).to_u128() * at(b, k - $i).to_u128()
					$low = $low.plus_wrap(p)
					if $low < p {
						$high = $high + 1
					}
					$i = $i + 1
				}
				$out = $out.append($low.to_u64_wrap())
				$low = $low.shr_zf_wrap(64).bitwise_or($high.to_u128().shl_wrap(64))
				$high = 0
			}
			$out.append($low.to_u64_wrap())
		}
	}

	## `a * m + c`.
	mul_add_small : List(U64), U64, U64 -> List(U64)
	mul_add_small = |a, m, c| {
		var $out = List.with_capacity(a.len() + 1)
		var $carry = c
		for x in a {
			p = x.to_u128() * m.to_u128() + $carry.to_u128()
			$out = $out.append(p.to_u64_wrap())
			$carry = p.shr_zf_wrap(64).to_u64_wrap()
		}
		if ($carry == 0) $out else $out.append($carry)
	}

	## Quotient and remainder by one limb `d > 0`.
	div_small : List(U64), U64 -> { q : List(U64), r : U64 }
	div_small = |a, d| {
		var $rev = List.with_capacity(a.len())
		var $r = 0.U64
		var $i = a.len()
		while $i > 0 {
			$i = $i - 1
			cur = $r.to_u128().shl_wrap(64).bitwise_or(at(a, $i).to_u128())
			$rev = $rev.append(cur.div_trunc_by(d.to_u128()).to_u64_wrap())
			$r = cur.rem_by(d.to_u128()).to_u64_wrap()
		}
		var $q = List.with_capacity(a.len())
		var $j = $rev.len()
		while $j > 0 {
			$j = $j - 1
			$q = $q.append(at($rev, $j))
		}
		{ q: trim($q), r: $r }
	}

	## `a * 10^k`.
	mul_pow10 : List(U64), U64 -> List(U64)
	mul_pow10 = |a, k| {
		var $out = a
		var $k = k
		while $k >= 19 {
			$out = mul_add_small($out, 10_000_000_000_000_000_000, 0)
			$k = $k - 19
		}
		if ($k == 0) $out else mul_add_small($out, pow10($k), 0)
	}

	## `a / 10^k` rounded down, and whether anything was lost.
	div_pow10 : List(U64), U64 -> { q : List(U64), lost : Bool }
	div_pow10 = |a, k| {
		var $q = a
		var $k = k
		var $lost = Bool.False
		while $k > 0 {
			step = $k.min(19)
			d = div_small($q, pow10(step))
			$q = d.q
			$lost = $lost or d.r != 0
			$k = $k - step
		}
		{ q: $q, lost: $lost }
	}

	## `10^k` for `k <= 19`.
	pow10 : U64 -> U64
	pow10 = |k| {
		var $p = 1.U64
		for _ in 0.U64..<k {
			$p = $p * 10
		}
		$p
	}

	## Decimal digits, "0" for zero.
	to_dec_str : List(U64) -> Str
	to_dec_str = |a| {
		var $rest = trim(a)
		var $parts = []
		while !$rest.is_empty() {
			d = div_small($rest, 10_000_000_000_000_000_000)
			$rest = d.q
			$parts = $parts.append(d.r)
		}
		var $out = ""
		var $i = $parts.len()
		while $i > 0 {
			$i = $i - 1
			part = at($parts, $i).to_str()
			if $out.is_empty() {
				$out = part
			} else {
				pad = "0".repeat(19 - part.count_utf8_bytes())
				$out = $out.concat(pad).concat(part)
			}
		}
		if ($out.is_empty()) "0" else $out
	}
}
