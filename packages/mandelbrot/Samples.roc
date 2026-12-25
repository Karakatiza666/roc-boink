import Math
import Paint

## The samples of a picture at rest (anti-aliasing): the kernels `flat`, `gather` and `resolve`, as
## those of `Math`, and the plan of `Sampler`, which runs them.
##
## A sample is the picture once more, each pixel moved by the same part of a pixel (`shift`), and the
## picture itself is the first one. The surface is cut into strips (`strips`); a sample of one is a
## tile. `flat` gives the tile its first states: a pixel whose neighbours are like it is finished, so the
## step kernel iterates the others only. `gather` adds the light of the tile to the sum of its
## strip, and `resolve` shows the mean of the sums.
Samples :: [].{

	## `flat`, `gather`: a grid of states, `stride` words each, the count the word `n_word`,
	## `width` by `height` pixels, and the part of it that counts: `rows` rows from row `top`.
	## `count`: the samples that are in the sum. `resolve`: `rows` of the surface in each sum, and
	## `count` samples in all.
	Params : { count : U32, height : U32, limit : U32, n_word : U32, rows : U32, stride : U32, top : U32, width : U32 }

	## The sum of up to 16 samples of a pixel: 21 bits for each of red (from bit 0 of `low`), green
	## and blue (to bit 30 of `high`), in units of 1/131071 of linear light.
	Sum : { high : U32, low : U32 }

	## Linear light, each channel in [0, 1].
	Light : { b : F32, g : F32, r : F32 }

	## A word of the first states of a tile, whose pixel (0, 0) is pixel (0, `top`) of the picture
	## in `words`. A flat pixel, one that all 8 neighbours are close to (`close`), has the outcome of
	## the picture; another one starts at nothing. `index` counts words, as one kernel then serves
	## the states of both step kernels.
	flat : U32, { params : q, words : w } -> U32
		where [q.at : q, U32 -> Samples.Params, w.at : w, U32 -> U32]
	flat = |index, inputs| {
		params = inputs.params.at(0)
		place = index.rem_by(params.stride)
		pixel = index.div_trunc_by(params.stride)
		x = pixel.rem_by(params.width)
		row = pixel.div_trunc_by(params.width)
		if row >= params.rows or (place != 0 and place != params.n_word) {
			return 0
		}
		y = row + params.top
		own = (y * params.width + x) * params.stride
		word = Math.outcome(inputs.words.at(own), inputs.words.at(own + params.n_word))
		var $same = word != 0
		var $k = 0.U32
		while $k < 9 and $same {
			# One more than the column and the row.
			column = x + $k.rem_by(3)
			line = y + $k.div_trunc_by(3)
			if column >= 1 and column <= params.width and line >= 1 and line <= params.height {
				at = ((line - 1) * params.width + column - 1) * params.stride
				$same = Samples.close(word, Math.outcome(inputs.words.at(at), inputs.words.at(at + params.n_word)))
			}
			$k = $k.plus_wrap(1)
		}
		if !$same {
			0
		} else if word == Math.inside {
			if (place == 0) 3 else params.limit
		} else if place == 0 {
			1
		} else {
			word
		}
	}

	## Whether two outcomes are nearly the same colour: both inside the set, or two counts at most a
	## quarter of an iteration apart (of 64 for all colours).
	close : U32, U32 -> Bool
	close = |a, b|
		if a == Math.inside or b == Math.inside or b == 0 {
			a == b
		} else {
			(if (a > b) a - b else b - a) <= 16384
		}

	## The sum of a strip with one more sample: the light of the states `words`, with the slope from
	## the four neighbours (as `Math.look` takes it).
	gather : U32, { params : q, sum : s, words : w } -> Samples.Sum
		where [q.at : q, U32 -> Samples.Params, s.at : s, U32 -> Samples.Sum, w.at : w, U32 -> U32]
	gather = |index, inputs| {
		params = inputs.params.at(0)
		x = index.rem_by(params.width)
		row = index.div_trunc_by(params.width)
		if row >= params.rows {
			return { high: 0, low: 0 }
		}
		y = row + params.top
		own = (y * params.width + x) * params.stride
		word = Math.outcome(inputs.words.at(own), inputs.words.at(own + params.n_word))
		old = if (params.count == 0) { high: 0, low: 0 } else inputs.sum.at(index)
		if !Math.escaped(word, params.limit) {
			return old
		}
		var $cx = 0.F32
		var $cy = 0.F32
		var $sx = 0.F32
		var $sy = 0.F32
		var $k = 0.U32
		while $k < 4 {
			# Left, right, up, down; one more than the column and the row.
			column = if ($k == 0) x else if ($k == 1) x + 2 else x + 1
			line = if ($k == 2) y else if ($k == 3) y + 2 else y + 1
			if column >= 1 and column <= params.width and line >= 1 and line <= params.height {
				at = ((line - 1) * params.width + column - 1) * params.stride
				n = Math.outcome(inputs.words.at(at), inputs.words.at(at + params.n_word))
				if Math.escaped(n, params.limit) {
					d = Math.rise(word, n)
					signed = if ($k == 0 or $k == 2) 0 - d else d
					if $k < 2 {
						$cx = $cx + signed
						$sx = $sx.max(d.abs())
					} else {
						$cy = $cy + signed
						$sy = $sy.max(d.abs())
					}
				}
			}
			$k = $k.plus_wrap(1)
		}
		light = Paint.light(word, { cx: $cx * 0.5, cy: $cy * 0.5, steep: ($sx * $sx + $sy * $sy).sqrt() })
		Samples.added(old, light.r, light.g, light.b)
	}

	## The sum with one more sample, red, green and blue of it in [0, 1]. (Three values, not a record: the reify
	## compiler does not get through a record from another function here.)
	added : Samples.Sum, F32, F32, F32 -> Samples.Sum
	added = |sum, red, green, blue| {
		r = sum.low.bitwise_and(0x001F_FFFF) + (red * 131071 + 0.5).to_u32_wrap()
		g = sum.low.shr_zf_wrap(21).bitwise_or(sum.high.bitwise_and(0x3FF).shl_wrap(11)) + (green * 131071 + 0.5).to_u32_wrap()
		b = sum.high.shr_zf_wrap(10) + (blue * 131071 + 0.5).to_u32_wrap()
		{ high: b.shl_wrap(10).bitwise_or(g.shr_zf_wrap(11)), low: g.shl_wrap(21).bitwise_or(r) }
	}

	## The mean of `count` samples.
	mean : Samples.Sum, U32 -> Samples.Light
	mean = |sum, count| {
		scale = 1 / (count.to_f32() * 131071)
		{
			b: sum.high.shr_zf_wrap(10).to_f32() * scale,
			g: sum.low.shr_zf_wrap(21).bitwise_or(sum.high.bitwise_and(0x3FF).shl_wrap(11)).to_f32() * scale,
			r: sum.low.bitwise_and(0x001F_FFFF).to_f32() * scale,
		}
	}

	## The colour of a surface pixel: the mean of its sum, in the first strip or a later one.
	resolve : U32, { params : q, sum1 : a, sum2 : b, sum3 : c, sum4 : d } -> Math.Colour
		where [q.at : q, U32 -> Samples.Params, a.at : a, U32 -> Samples.Sum, b.at : b, U32 -> Samples.Sum, c.at : c, U32 -> Samples.Sum, d.at : d, U32 -> Samples.Sum]
	resolve = |index, inputs| {
		params = inputs.params.at(0)
		size = params.rows * params.width
		strip = index.div_trunc_by(size)
		at = index.rem_by(size)
		sum =
			if strip == 0 {
				inputs.sum1.at(at)
			} else if strip == 1 {
				inputs.sum2.at(at)
			} else if strip == 2 {
				inputs.sum3.at(at)
			} else {
				inputs.sum4.at(at)
			}
		Paint.screen(Samples.mean(sum, params.count), index)
	}

	## The most samples of a picture, itself one of them.
	most : U32
	most = 16

	## Where sample `k` is in a pixel, right of and above its center: the Halton points of 2 and 3, in
	## 1/256 of a pixel, so that adding one to a place in a grid is exact in F32. The picture is
	## sample 0. The first 2, 4, 8 and 16 have their mean at the center, or near it.
	shift : U32 -> { x : F32, y : F32 }
	shift = |k| if (k == 0) { x: 0, y: 0 } else { x: halton(k, 2) - 0.5, y: halton(k, 3) - 0.5 }

	## The samples after which the surface shows them.
	shows : U32 -> Bool
	shows = |count| [2.U32, 4, 8, 16].contains(count)

	## How many samples a picture gets, when the first one after it took `ms`: work for up to about 3
	## seconds, which any input ends, but two samples always.
	wanted : U64 -> U32
	wanted = |ms| if (ms <= 200) 16 else if (ms <= 400) 8 else if (ms <= 800) 4 else 2

	## Whether the first sample after the picture takes over 3 seconds, when `done` of its `of`
	## strips took `ms`. For a picture with no table far below F32 (`Check` found its table wrong): there a
	## sample runs every iteration, as long as the picture itself, so it gets none.
	hopeless : U64, U64, U64 -> Bool
	hopeless = |ms, done, of| ms * of > done * 3000

	## One of the up to 4 strips of a surface: `rows` rows from row `from`. Its tile has a row more
	## above and below, where the surface has one, for the slope: `height` rows from row `top`.
	Strip : { from : U32, height : U32, rows : U32, top : U32 }

	strips : U32 -> List(Samples.Strip)
	strips = |height| {
		most_rows = Samples.strip_rows(height)
		[0.U32, 1, 2, 3].keep_if(|i| i * most_rows < height).map(
			|i| {
				from = i * most_rows
				end = height.min(from + most_rows)
				top = if (from == 0) 0 else from - 1
				{ from, height: height.min(end + 1) - top, rows: end - from, top }
			},
		)
	}

	strip_rows : U32 -> U32
	strip_rows = |height| (height + 3).div_trunc_by(4)

	## The pixels of the largest strip of a surface, and of its tile.
	strip_pixels : { height : U32, width : U32, .. } -> U32
	strip_pixels = |size| Samples.strip_rows(size.height) * size.width

	tile_pixels : { height : U32, width : U32, .. } -> U32
	tile_pixels = |size| (Samples.strip_rows(size.height) + 2) * size.width
}

# The digits of `k` in this base, mirrored at the point.
halton : U32, U32 -> F32
halton = |k, base| {
	var $k = k
	var $part = 1.0.F32
	var $sum = 0.0.F32
	while $k > 0 {
		$part = $part / base.to_f32()
		$sum = $sum + $part * $k.rem_by(base).to_f32()
		$k = $k.div_trunc_by(base)
	}
	($sum * 256 + 0.5).to_u32_wrap().to_f32() / 256
}

# 16 full samples fit in a sum, and no channel runs into another.
expect {
	run = |light| [0.U32, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15].fold({ high: 0, low: 0 }, |sum, _| Samples.added(sum, light.r, light.g, light.b))
	near = |a, b| (a - b).abs() < 0.00001
	back = |light| {
		m = Samples.mean(run(light), 16)
		near(m.r, light.r) and near(m.g, light.g) and near(m.b, light.b)
	}
	back({ b: 1, g: 1, r: 1 }) and back({ b: 0, g: 1, r: 0 }) and back({ b: 1, g: 0, r: 0 }) and back({ b: 0.25, g: 0.0625, r: 0.75 })
}

# The mean of different samples.
expect {
	sum = Samples.added(Samples.added({ high: 0, low: 0 }, 0, 0.25, 0.5), 1, 0.75, 0)
	m = Samples.mean(sum, 2)
	(m.b - 0.25).abs() < 0.00001 and (m.g - 0.5).abs() < 0.00001 and (m.r - 0.5).abs() < 0.00001
}

# The samples are in the pixel, at different places, and 4, 8 and 16 of them about its center.
expect {
	all = [0.U32, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15].map(Samples.shift)
	off = |n| {
		sum = all.take_first(n).fold({ x: 0.0.F32, y: 0.0.F32 }, |s, p| { x: s.x + p.x, y: s.y + p.y })
		(sum.x / n.to_f32()).abs().max((sum.y / n.to_f32()).abs())
	}
	apart = |a, b| (a.x - b.x).abs().max((a.y - b.y).abs()) > 0.05
	pairs = all.fold_with_index(Bool.True, |fine, a, i| fine and all.drop_first(i + 1).all(|b| apart(a, b)))
	all.all(|p| p.x.abs() < 0.5 and p.y.abs() < 0.5) and pairs and off(4) < 0.1 and off(8) < 0.06 and off(16) < 0.05
}

# The strips have each row once, and their tiles a row more at each side where there is one.
expect [1.U32, 2, 5, 8, 9, 140, 1080, 2101].all(
	|height| {
		strips = Samples.strips(height)
		end = strips.fold(0.U32, |next, s| if (s.from == next and s.rows > 0) next + s.rows else 100_000)
		fits = |s| s.rows <= Samples.strip_rows(height) and s.height <= Samples.strip_rows(height) + 2
		borders = |s| s.top == (if (s.from == 0) 0 else s.from - 1) and s.top + s.height == height.min(s.from + s.rows + 1)
		end == height and strips.len() <= 4 and strips.all(|s| fits(s) and borders(s))
	},
)

expect [0.U64, 200, 300, 600, 5000].map(Samples.wanted) == [16, 16, 8, 4, 2]

expect Samples.hopeless(751, 1, 4) and !Samples.hopeless(750, 1, 4) and !Samples.hopeless(3000, 4, 4) and Samples.hopeless(3001, 1, 1)
