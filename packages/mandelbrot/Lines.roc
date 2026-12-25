import floatexp.Complex
import floatexp.FloatExp
import Camera
import Cpu
import Kernels
import Math
import Orbit
import Paint
import Render

## A prototype: reuse of whole rows and columns while the view zooms (the idea of XaoS, on the GPU).
## Not a level at a step that is a power of 2 (`Levels`), but one grid whose columns and rows
## each have a place of their own. For the next view the old lines that lie well stay (`plan`), the
## gaps that are too wide get new ones, as many as the time allows, and only the pixels on new
## lines are solved: the `cells` of one tile. `weave` puts them and the old pixels into the next
## grid. A frame finds the grid pixels about each pixel of the surface in two tables, one for the
## columns and one for the rows (`looks`), so it waits for nothing: it shows the grid there is.
Lines :: [].{

	## A grid of field words, a word for each column of each row. `columns`: how far each one is right of the
	## center of `view`, `rows`: how far down, both in pixels of `view`, in ascending order.
	Grid(b) : { columns : List(F64), rows : List(F64), view : Orbit.View, words : b }

	## The new pixels of the next grid, as the step kernels see them, one after the other: first those on
	## new columns, row by row (`split` of them), then the rest of the new rows. Words: the
	## numbers of new columns, `split`, old columns, rows, and pixels; then the places as F32 bits: the new
	## columns, all rows, the new rows, the old columns.
	cell : U32, c -> { x : F32, y : F32 }
		where [c.at : c, U32 -> U32]
	cell = |index, cells| {
		fresh = cells.at(0)
		split = cells.at(1)
		var $x = 0.U32
		var $y = 0.U32
		if index < split {
			$x = 5 + index.rem_by(fresh.max(1))
			$y = 5 + fresh + index.div_trunc_by(fresh.max(1))
		} else {
			old = cells.at(2).max(1)
			after = 5 + fresh + cells.at(3)
			rest = index - split
			$y = after + rest.div_trunc_by(old)
			# The old columns are the last ones.
			$x = after + (cells.at(4) - split).div_trunc_by(old) + rest.rem_by(old)
		}
		{ x: F32.from_bits(cells.at($x)), y: F32.from_bits(cells.at($y)) }
	}

	## `Math.direct` for the pixels of `cells`. `off_x`, `off_y`: the center of the places, from `c`.
	direct : U32, { cells : c, params : q, state : p } -> Math.DirectState
		where [c.at : c, U32 -> U32, q.at : q, U32 -> Math.DirectParams, p.at : p, U32 -> Math.DirectState]
	direct = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, n: 0, zi: 0, zr: 0 } else kept
		if start.done != 0 or index >= inputs.cells.at(4) {
			return start
		}
		place = Lines.cell(index, inputs.cells)
		Math.direct_run(params, start, params.cr + (place.x + params.off_x) * params.step, params.ci + (params.off_y - place.y) * params.step)
	}

	shallow : U32, { cells : c, params : q, plain : r, state : p } -> Math.PerturbState
		where [c.at : c, U32 -> U32, q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint, p.at : p, U32 -> Math.PerturbState]
	shallow = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 } else kept
		if start.done != 0 or index >= inputs.cells.at(4) {
			return start
		}
		place = Lines.cell(index, inputs.cells)
		Math.shallow_run(params, start, (place.x + params.off_x) * params.step_m, (params.off_y - place.y) * params.step_m, inputs.plain)
	}

	perturb : U32, { cells : c, orbit : o, params : q, plain : r, state : p, table : t } -> Math.PerturbState
		where [c.at : c, U32 -> U32, o.at : o, U32 -> Complex, q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint, p.at : p, U32 -> Math.PerturbState, t.at : t, U32 -> Math.BlaEntry]
	perturb = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 } else kept
		if start.done != 0 or index >= inputs.cells.at(4) {
			return start
		}
		place = Lines.cell(index, inputs.cells)
		Math.perturb_run(params, start, (place.x + params.off_x) * params.step_m, (params.off_y - place.y) * params.step_m, { orbit: inputs.orbit, plain: inputs.plain, table: inputs.table })
	}

	## A pixel of the next grid. `map`: the columns and rows of it, the numbers of `cells` (new
	## columns, `split`, old columns), the columns of the old grid, and `stride` and `n_word` of the states; then three words for each
	## column and each row: 1 for a new one, its number among the new ones or in the old grid, and (a
	## column that stays) its number among those.
	weave : U32, { map : m, old : w, words : s } -> U32
		where [m.at : m, U32 -> U32, w.at : w, U32 -> U32, s.at : s, U32 -> U32]
	weave = |index, inputs| {
		columns = inputs.map.at(0)
		if index >= columns * inputs.map.at(1) {
			return 0
		}
		c = 8 + index.rem_by(columns) * 3
		y = index.div_trunc_by(columns)
		r = 8 + (columns + y) * 3
		column = inputs.map.at(c + 1)
		row = inputs.map.at(r + 1)
		if inputs.map.at(c) == 0 and inputs.map.at(r) == 0 {
			return inputs.old.at(row * inputs.map.at(5) + column)
		}
		at = if (inputs.map.at(c) == 1) y * inputs.map.at(2) + column else inputs.map.at(3) + row * inputs.map.at(4) + inputs.map.at(c + 2)
		base = at * inputs.map.at(6)
		Math.outcome(inputs.words.at(base), inputs.words.at(base + inputs.map.at(7)))
	}

	## What `colour` and `lay` read: `lines`, the words of the grid; `looks`, the numbers of its columns
	## and rows (0: there is no grid) and two unused words, then for each column of the surface and for each row
	## the place in the grid in lines (below 0: outside) and the lines for a pixel of the surface
	## there, as F32 bits; and the layers under it (`Math.look`; no picture, so `params` 0 is only
	## the limit, the look and the width of the surface).
	##
	## `Math.colour` for the grid, with the layers where it has nothing.
	colour : U32, { layer1 : a, layer2 : b, layer3 : c, layer4 : d, layer5 : e, lines : l, looks : k, params : q } -> Math.Colour
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, e.at : e, U32 -> U32, l.at : l, U32 -> U32, k.at : k, U32 -> U32, q.at : q, U32 -> Math.GridParams]
	colour = |index, inputs| {
		head = inputs.params.at(0)
		columns = inputs.looks.at(0).to_i32_wrap()
		rows = inputs.looks.at(1).to_i32_wrap()
		sx = 4 + index.rem_by(head.width) * 2
		sy = 4 + (head.width + index.div_trunc_by(head.width)) * 2
		gx = F32.from_bits(inputs.looks.at(sx))
		gy = F32.from_bits(inputs.looks.at(sy))
		var $word = 0
		var $cx = 0.F32
		var $cy = 0.F32
		var $sx = 0.F32
		var $sy = 0.F32
		if columns > 0 and gx >= 0 and gy >= 0 {
			across = F32.from_bits(inputs.looks.at(sx + 1))
			down = F32.from_bits(inputs.looks.at(sy + 1))
			column = (gx + 0.5).to_u32_wrap().to_i32_wrap()
			row = (gy + 0.5).to_u32_wrap().to_i32_wrap()
			left = gx.to_u32_wrap().to_i32_wrap()
			top = gy.to_u32_wrap().to_i32_wrap()
			fx = gx - left.to_f32()
			fy = gy - top.to_f32()
			# Between lines that are more than a pixel apart the count is one between theirs.
			wide = across < 0.999 or down < 0.999
			var $sum = 0.F32
			var $low = 0.F32
			var $high = 0.F32
			var $all = Bool.True
			# 0 the nearest pixel, 1 to 4 the corners about the place, 5 to 8 the neighbours.
			var $k = 0.U32
			while $k < 9 {
				corner = $k >= 1 and $k < 5
				right = $k == 2 or $k == 4
				lower = $k == 3 or $k == 4
				x = if ($k == 0 or $k >= 7) column else if (corner) (if (right) left.plus_wrap(1) else left) else if ($k == 5) column.minus_wrap(1) else column.plus_wrap(1)
				y = if ($k == 0 or $k == 5 or $k == 6) row else if (corner) (if (lower) top.plus_wrap(1) else top) else if ($k == 7) row.minus_wrap(1) else row.plus_wrap(1)
				there = x >= 0 and y >= 0 and x < columns and y < rows
				n = if (there) inputs.lines.at((y.times_wrap(columns).plus_wrap(x)).to_u32_wrap()) else 0
				if $k == 0 {
					$word = n
				} else {
					known = Math.escaped(n, head.limit)
					d = Math.rise($word, n)
					if corner {
						if known {
							$sum = $sum + d * (if (right) fx else 1 - fx) * (if (lower) fy else 1 - fy)
							$low = $low.min(d)
							$high = $high.max(d)
						} else {
							$all = Bool.False
						}
					} else if known {
						signed = if ($k == 5 or $k == 7) 0 - d else d
						if $k < 7 {
							$cx = $cx + signed
							$sx = $sx.max(d.abs())
						} else {
							$cy = $cy + signed
							$sy = $sy.max(d.abs())
						}
					}
				}
				# A plain picture needs the pixel only, and so does one that shows no count.
				$k = if ($k == 0 and (head.look == 0 or !Math.escaped($word, head.limit))) 9 else if ($k == 0 and !wide) 5 else $k.plus_wrap(1)
			}
			if wide and $all and $high - $low < 16 and head.look == 1 and Math.escaped($word, head.limit) {
				$word = $word.plus_wrap(($sum * 65536 + 2097152.5).to_u32_wrap()).minus_wrap(2097152)
			}
			$cx = $cx * 0.5 * across
			$cy = $cy * 0.5 * down
			$sx = $sx * across
			$sy = $sy * down
		}
		var $steep = ($sx * $sx + $sy * $sy).sqrt()
		if $word == 0 {
			below = Math.look(index, { layer1: inputs.layer1, layer2: inputs.layer2, layer3: inputs.layer3, layer4: inputs.layer4, layer5: inputs.layer5, params: inputs.params, words: inputs.layer1 }, head.look == 1)
			$word = below.word
			$cx = below.around.cx
			$cy = below.around.cy
			$steep = below.around.steep
		}
		if !Math.escaped($word, head.limit) {
			return { a: 1, b: 0, g: 0, r: 0 }
		}
		if head.look == 0 {
			return Paint.shade($word)
		}
		Paint.lit($word, index, { cx: $cx, cy: $cy, steep: $steep })
	}

	## `Math.lay` for the grid: the word of the nearest pixel, else that of the layers, four at most: the output is one more storage
	## buffer, and a kernel has 8.
	lay : U32, { layer1 : a, layer2 : b, layer3 : c, layer4 : d, lines : l, looks : k, params : q } -> U32
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, l.at : l, U32 -> U32, k.at : k, U32 -> U32, q.at : q, U32 -> Math.GridParams]
	lay = |index, inputs| {
		width = inputs.params.at(0).width
		gx = F32.from_bits(inputs.looks.at(4 + index.rem_by(width) * 2))
		gy = F32.from_bits(inputs.looks.at(4 + (width + index.div_trunc_by(width)) * 2))
		var $word = 0
		if inputs.looks.at(0) > 0 and gx >= 0 and gy >= 0 {
			$word = inputs.lines.at((gy + 0.5).to_u32_wrap() * inputs.looks.at(0) + (gx + 0.5).to_u32_wrap())
		}
		if $word == 0 {
			$word = Math.look(index, { layer1: inputs.layer1, layer2: inputs.layer2, layer3: inputs.layer3, layer4: inputs.layer4, layer5: inputs.layer4, params: inputs.params, words: inputs.layer1 }, Bool.False).word
		}
		$word
	}

	## The next grid: `columns` and `rows` as in `Grid`, for the view that `plan` had as `first`.
	## `cells` and `map`: the bytes for `cell` and `weave`. `pixels`: how many are solved.
	Plan : { cells : List(U8), columns : List(F64), map : List(U8), pixels : U32, rows : List(F64) }

	## What a plan is for: a surface of `width` by `height` pixels that shows the views from `first` (where
	## the grid is ready) to `last`. `grain`: the widest gap between two lines that is good, in pixels of
	## the surface. At most `most` pixels are solved, else the new lines are farther apart, and the grid has
	## at most `room` pixels. `n_word`, `stride`: those of the states (`Math.GridParams`).
	Want : { first : Orbit.View, grain : F64, height : U32, last : Orbit.View, most : U32, n_word : U32, room : U32, stride : U32, width : U32 }

	## The next grid from `grid`; None when that one is good for `last`, or the time is too short for any new line.
	plan : Lines.Grid(b), Lines.Want -> [None, Some(Lines.Plan)]
	plan = |grid, want| {
		place = within(grid.view, want.first)
		next = within(want.last, want.first)
		axis = |lines, shift, size, next_shift| {
			half = size.div_trunc_by(2).to_f64()
			(low, high) = (0 - half, size.to_f64() - half - 1)
			(low_then, high_then) = (low * next.ratio + next_shift, high * next.ratio + next_shift)
			old = lines.map(|at| at * place.ratio + shift)
			if next.ratio >= 1 {
				# On the way out the lines about the view are for the scale of `last`.
				zone = { far: next.ratio, from: low.min(low_then), near: 1, near_from: low, near_to: high, to: high.max(high_then) }
				{ kept: thinned(old, zone), zone }
			} else {
				zone = { far: 1, from: low, near: next.ratio, near_from: low_then, near_to: high_then, to: high }
				{ kept: thinned(old, zone), zone }
			}
		}
		across = axis(grid.columns, place.x, want.width, next.x)
		down = axis(grid.rows, place.y, want.height, next.y)
		(gaps_x, gaps_y) = (gaps(across.kept, across.zone), gaps(down.kept, down.zone))
		old_columns = across.kept.keep_if(|l| l.from >= 0).len()
		old_rows = down.kept.keep_if(|l| l.from >= 0).len()
		# The new lines beyond the old ones come first, as fine as the time allows, so the view is covered. Then
		# the widest gaps between old lines, one after the other while there is time.
		(sides_x, sides_y) = (gaps_x.keep_if(|g| g.side != Inner), gaps_y.keep_if(|g| g.side != Inner))
		new_x = across.kept.len() - old_columns
		new_y = down.kept.len() - old_rows
		fits = |fresh, more| {
			rows = old_rows + more
			fresh * rows + old_columns * more <= want.most.to_u64() and (old_columns + fresh) * rows <= want.room.to_u64()
		}
		found = [1.0.F64, 1.25, 1.5, 2, 2.5, 3, 4, 6, 8, 12, 16].map(|times| want.grain * times).keep_if(|grain| fits(new_x + needed(sides_x, grain), new_y + needed(sides_y, grain))).first()
		match found {
			Ok(side) => {
				wide = |list, is_column| list.keep_if(|g| new_lines(g, want.grain) > 0).map(|g| { gap: g, is_column })
				worst = wide(gaps_x, Bool.True).concat(wide(gaps_y, Bool.False)).keep_if(|g| g.gap.side == Inner).sort_with(
					|a, b| {
						(x, y) = (a.gap.length / a.gap.grain, b.gap.length / b.gap.grain)
						# Of gaps that are as wide, the one nearer to the middle of the view.
						if (x > y * 1.02) Before else if (y > x * 1.02) After else if (a.gap.middle.abs() < b.gap.middle.abs()) Before else After
					},
				)
				var $x = sides_x
				var $y = sides_y
				var $fresh = new_x + needed(sides_x, side)
				var $more = new_y + needed(sides_y, side)
				for { gap, is_column } in worst {
					n = new_lines(gap, want.grain)
					(fresh, more) = if (is_column) ($fresh + n, $more) else ($fresh, $more + n)
					if fits(fresh, more) {
						$fresh = fresh
						$more = more
						if is_column {
							$x = $x.append(gap)
						} else {
							$y = $y.append(gap)
						}
					}
				}
				if $fresh + $more == 0 {
					return None
				}
				in_order = |list| list.sort_with(|a, b| if (a.after < b.after) Before else if (a.after > b.after) After else Same)
				lines_of = |g| new_lines(g, if (g.side == Inner) want.grain else side)
				columns = filled(across.kept, in_order($x), lines_of)
				rows = filled(down.kept, in_order($y), lines_of)
				Some(woven(columns, rows, grid.columns.len(), want))
			}
			_ => None
		}
	}

	## The two tables of `colour`, for a surface of `width` by `height` pixels that shows `view`.
	looks : Lines.Grid(b), Orbit.View, U32, U32 -> List(U8)
	looks = |grid, view, width, height| {
		place = within(grid.view, view)
		half = |size| size.div_trunc_by(2).to_f64()
		out = [grid.columns.len().to_u32_wrap(), grid.rows.len().to_u32_wrap(), 0, 0]
		x = table(out, grid.columns.map(|at| at * place.ratio + place.x + half(width)), width)
		Cpu.word_bytes(table(x, grid.rows.map(|at| at * place.ratio + place.y + half(height)), height))
	}

	## The size of a buffer for `looks`.
	looks_size : U32, U32 -> U64
	looks_size = |width, height| 16 + (width.to_u64() + height.to_u64()) * 8

	## The part of the surface that the grid covers with gaps of at most `most` pixels, along each axis: whether that is all of it.
	covers : Lines.Grid(b), Orbit.View, U32, U32, F64 -> Bool
	covers = |grid, view, width, height, most| {
		place = within(grid.view, view)
		axis = |lines, shift, size| {
			half = size.div_trunc_by(2).to_f64()
			zone = { far: 1, from: 0 - half, near: 1, near_from: 0 - half, near_to: size.to_f64() - half - 1, to: size.to_f64() - half - 1 }
			seen = lines.map(|at| at * place.ratio + shift).keep_if(|at| at >= zone.from - most and at <= zone.to + most)
			!seen.is_empty() and gaps(seen.map(|at| { at, from: 0 }), zone).all(|g| g.length <= most)
		}
		axis(grid.columns, place.x, width) and axis(grid.rows, place.y, height)
	}

	## A layer or a picture on every pixel as a grid.
	uniform : Render.Layer(b) -> Lines.Grid(b)
	uniform = |layer| {
		line = |size| List.repeat({}, size.to_u64()).map_with_index(|_, i| i.to_f64() - size.div_trunc_by(2).to_f64())
		{ columns: line(layer.width), rows: line(layer.height), view: layer.view, words: layer.words }
	}

	## The step kernel for the pixels of `cells`, of the kind of `sources`.
	step! : g, Render.Picture(b), Render.Sources(b, p) => Try(Render.Sources(b, p), [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(p, b, sf, t, e)]
	step! = |gpu, picture, sources| Ok({ ..sources, step: gpu.pipeline!(if (sources.deep) Kernels.perturb_lines else if (picture.kind == Perturb) Kernels.shallow_lines else Kernels.direct_lines)? })

	## `Render.piece!` for the `count` pixels of `cells`.
	piece! : g, Render.Picture(b), Render.Sources(b, p), b, b, U32 => Try(Render.Picture(b), [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(p, b, sf, t, e)]
	piece! = |gpu, picture, sources, params, cells, count| {
		room = picture.room
		(from, to) = (Buf(room.now), Buf(room.next))
		binds = match sources.orbit {
			Deep(d) => [Buf(cells), Buf(d.orbit), Buf(params), Buf(d.plain), from, Buf(d.table), to]
			Shallow(plain) => [Buf(cells), Buf(params), Buf(plain), from, to]
			None => [Buf(cells), Buf(params), from, to]
		}
		gpu.dispatch_grid!(sources.step, binds, Render.grid(count))?
		Ok({ ..picture, room: { ..room, next: room.now, now: room.next } })
	}

	## The next grid in `out`, from the old one and the solved `picture` of the cells.
	weave! : g, Lines.Grid(b), Lines.Plan, Orbit.View, Render.Picture(b), b => Try(Lines.Grid(b), [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(p, b, sf, t, e)]
	weave! = |gpu, grid, next, view, picture, out| {
		kernel = gpu.pipeline!(Kernels.weave)?
		map = gpu.upload!({ usage: [Storage], owner: Task }, next.map)?
		pixels = (next.columns.len() * next.rows.len()).to_u32_wrap()
		gpu.dispatch_grid!(kernel, [Buf(map), Buf(grid.words), Buf(picture.room.now), Buf(out)], Render.grid(pixels))?
		Ok({ columns: next.columns, rows: next.rows, view, words: out })
	}

	## `Render.paint!` of the grid with `layers` under it. `params`: a buffer with the `Render.scene_bytes` of the
	## layers, `table`: one with `looks`.
	paint! : g, Render.Target(sf), Lines.Grid(b), List(Render.Layer(b)), b, b => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(p, b, sf, t, e)]
	paint! = |gpu, target, grid, layers, params, table_buffer| {
		kernel = gpu.pipeline!(Kernels.colour_lines)?
		gpu.dispatch_grid!(kernel, under(grid, layers, params, table_buffer).append(Surf(target.surface)), Render.grid(target.width * target.height))
	}

	## `Render.lay!` of the grid with `layers` under it.
	lay! : g, Lines.Grid(b), List(Render.Layer(b)), Orbit.View, { height : U32, width : U32 }, b => Try(Render.Layer(b), [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(p, b, sf, t, e)]
	lay! = |gpu, grid, layers, view, { height, width }, out| {
		kernel = gpu.pipeline!(Kernels.lay_lines)?
		scene = { layers: layers.take_first(4), main: None }
		params = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, view, width, height, Plain))?
		places = gpu.upload!({ usage: [Storage], owner: Task }, Lines.looks(grid, view, width, height))?
		gpu.dispatch_grid!(kernel, under(grid, layers, params, places).drop_at(4).append(Buf(out)), Render.grid(width * height))?
		Ok({ height, view, width, words: out })
	}
}

# A line of the next grid: its place, and its number in the old grid (below 0: a new one).
Line : { at : F64, from : I64 }

# The lines between `from` and `to`. From `near_from` to `near_to` a grain of 1 is a gap of `near`, outside one of `far`.
Zone : { far : F64, from : F64, near : F64, near_from : F64, near_to : F64, to : F64 }

# A stretch without a line, `length` long, from the line `after` (or, `First`, up to the first line).
Gap : { after : U64, grain : F64, length : F64, middle : F64, side : [First, Inner, Last] }

# The place `at` in pixels of the view `a` is `at * ratio + x` (right) or `+ y` (down) in those of `b`.
within : Orbit.View, Orbit.View -> { ratio : F64, x : F64, y : F64 }
within = |a, b| {
	ratio: a.scale.div_by(b.scale).to_f64(),
	x: Camera.pixels(a.center_re.minus(b.center_re), b.scale),
	y: 0 - Camera.pixels(a.center_im.minus(b.center_im), b.scale),
}

under : Lines.Grid(b), List(Render.Layer(b)), b, b -> List([Buf(b), Tex(t), Surf(sf)])
under = |grid, layers, params, table_buffer| {
	layer = |i| Buf(layers.get(i).map_ok(|l| l.words) ?? grid.words)
	[layer(0), layer(1), layer(2), layer(3), layer(4), Buf(grid.words), Buf(table_buffer), Buf(params)]
}

# The old lines that stay: one goes only if the gap that it leaves is still good, so nothing between
# the old lines is solved again on a zoom out. With none, one new line.
thinned : List(F64), Zone -> List(Line)
thinned = |old, zone| {
	# As few go as the grid has room for: 1.2 lines for a pixel.
	most = ((zone.near_to - zone.near_from) / zone.near + (zone.near_from - zone.from + zone.to - zone.near_to) / zone.far + 1) * 1.2
	tries = [0.F64, 1, 1.2, 1.42].map(|gap| spaced(old, zone, gap)).keep_if(|lines| lines.len().to_f64() <= most)
	tries.first() ?? spaced(old, zone, slack)
}

spaced : List(F64), Zone, F64 -> List(Line)
spaced = |old, zone, gap| {
	seen = old.map_with_index(|at, i| { at, from: i.to_i64_wrap() }).keep_if(|l| l.at >= zone.from - 0.5 and l.at <= zone.to + 0.5)
	var $out = []
	var $last = -1.0e300.F64
	var $i = 0.U64
	for line in seen {
		$i = $i + 1
		step = if (line.at >= zone.near_from and line.at <= zone.near_to) zone.near else zone.far
		stays = match seen.get($i) {
			Ok(next) => next.at - $last > step * gap
			Err(_) => Bool.True
		}
		if stays {
			$out = $out.append(line)
			$last = line.at
		}
	}
	if ($out.is_empty()) [{ at: (zone.from + zone.to) * 0.5, from: -1 }] else $out
}

# The gaps wider than a line of the finest grain, in order.
gaps : List(Line), Zone -> List(Gap)
gaps = |lines, zone| {
	grain = |middle| if (middle >= zone.near_from and middle <= zone.near_to) zone.near else zone.far
	(first, last) = (lines.first() ?? { at: 0, from: 0 }, lines.last() ?? { at: 0, from: 0 })
	var $out = []
	if first.at - zone.from > 0.5 {
		$out = $out.append({ after: 0, grain: grain((first.at + zone.from) * 0.5), length: first.at - zone.from, middle: zone.from, side: First })
	}
	var $at = first.at
	var $i = 0.U64
	for line in lines.drop_first(1) {
		length = line.at - $at
		g = grain((line.at + $at) * 0.5)
		if length > g * 1.01 {
			$out = $out.append({ after: $i, grain: g, length, middle: (line.at + $at) * 0.5, side: Inner })
		}
		$at = line.at
		$i = $i + 1
	}
	if zone.to - last.at > 0.5 {
		$out = $out.append({ after: $i, grain: grain((last.at + zone.to) * 0.5), length: zone.to - last.at, middle: zone.to, side: Last })
	}
	$out
}

# Old lines that stay may be this much farther apart than the grain: one of two at 0.8 pixels leaves a gap of 1.6.
slack : F64
slack = 1.62

# The new lines of a gap, so that none is wider than `grain`. At a side one lies on the edge.
new_lines : Gap, F64 -> U64
new_lines = |gap, grain| {
	if gap.side == Inner and gap.length <= gap.grain * grain * slack {
		return 0
	}
	parts = (0 - ((0 - gap.length / (gap.grain * grain) + 0.01).floor_to_i64_try() ?? 0)).max(1).to_u64_wrap()
	if (gap.side == Inner) parts - 1 else parts
}

needed : List(Gap), F64 -> U64
needed = |list, grain| list.fold(0, |sum, gap| sum + new_lines(gap, grain))

# The lines with the new ones in the gaps.
filled : List(Line), List(Gap), (Gap -> U64) -> List(Line)
filled = |lines, list, new| {
	at_gap = |i, side| list.keep_if(|g| g.after == i and g.side == side).first()
	var $out = []
	first = (lines.first() ?? { at: 0, from: 0 }).at
	match at_gap(0, First) {
		Ok(gap) => {
			n = new(gap)
			for k in 0.U64..<n {
				$out = $out.append({ at: first - gap.length * (n - k).to_f64() / n.to_f64(), from: -1 })
			}
		}
		Err(_) => {}
	}
	# The gaps are in the order of the lines.
	var $rest = list.keep_if(|g| g.side != First)
	var $i = 0.U64
	for line in lines {
		$out = $out.append(line)
		match $rest.first() {
			Ok(gap) if gap.after == $i => {
				n = new(gap)
				parts = if (gap.side == Inner) n + 1 else n
				for k in 0.U64..<n {
					$out = $out.append({ at: line.at + gap.length * (k + 1).to_f64() / parts.to_f64(), from: -1 })
				}
				$rest = $rest.drop_first(1)
			}
			_ => {}
		}
		$i = $i + 1
	}
	$out
}

woven : List(Line), List(Line), U64, Lines.Want -> Lines.Plan
woven = |columns, rows, old_width, want| {
	bits = |lines| lines.map(|l| l.at.to_f32_wrap().to_bits())
	is_new = |l| l.from < 0
	(new_columns, new_rows) = (columns.keep_if(is_new), rows.keep_if(is_new))
	fresh = new_columns.len().to_u32_wrap()
	kept = columns.len().to_u32_wrap() - fresh
	split = fresh * rows.len().to_u32_wrap()
	pixels = split + kept * new_rows.len().to_u32_wrap()
	cells = [fresh, split, kept, rows.len().to_u32_wrap(), pixels].concat(bits(new_columns)).concat(bits(rows)).concat(bits(new_rows)).concat(bits(columns.keep_if(|l| l.from >= 0)))
	head = [columns.len().to_u32_wrap(), rows.len().to_u32_wrap(), fresh, split, kept, old_width.to_u32_wrap(), want.stride, want.n_word]
	entries = |start, lines| {
		var $out = start
		var $fresh = 0.U32
		var $kept = 0.U32
		for line in lines {
			if line.from < 0 {
				$out = $out.append(1).append($fresh).append(0)
				$fresh = $fresh + 1
			} else {
				$out = $out.append(0).append(line.from.to_u32_wrap()).append($kept)
				$kept = $kept + 1
			}
		}
		$out
	}
	{ cells: Cpu.word_bytes(cells), columns: columns.map(|l| l.at), map: Cpu.word_bytes(entries(entries(head, columns), rows)), pixels, rows: rows.map(|l| l.at) }
}

# For each pixel of a side of the surface its place among the lines, at `places` pixels, and the lines for a pixel there.
table : List(U32), List(F64), U32 -> List(U32)
table = |start, places, size| {
	count = places.len()
	at = |i| places.get(i) ?? 0
	outside = (-1.0.F32).to_bits()
	var $out = start
	# The last line that is not right of the pixel.
	var $i = 0.U64
	for pixel in 0.U32..<size {
		x = pixel.to_f64()
		while $i + 1 < count and at($i + 1) <= x {
			$i = $i + 1
		}
		here = at($i)
		(place, lines) =
			if count < 2 {
				(-1, 1)
			} else if x < here {
				# Left of the first line.
				(if (here - x <= 0.75) 0 else -1, 1 / (at(1) - here))
			} else if $i + 1 == count {
				(if (x - here <= 0.75) $i.to_f64() else -1, 1 / (here - at($i - 1)))
			} else {
				part = (x - here) / (at($i + 1) - here)
				# About the nearest line.
				near = if (part >= 0.5) $i + 1 else $i
				(low, high) = (if (near == 0) 0 else near - 1, (near + 1).min(count - 1))
				($i.to_f64() + part, (high - low).to_f64() / (at(high) - at(low)))
			}
		$out = $out.append(if (place < 0) outside else place.to_f32_wrap().to_bits()).append(lines.to_f32_wrap().to_bits())
	}
	$out
}

test_size : { height : U32, width : U32 }
test_size = { height: 48, width: 64 }

test_view : F64 -> Orbit.View
test_view = |octaves| {
	view = Camera.zoom({ im: Camera.number(0.13182590420533, 6), re: Camera.number(-0.743643887037151, 6), span: FloatExp.from_f64(1.0e-6) }, test_size.height, (2.0.F64).pow(octaves), { x: 11, y: -6 })
	{ center_im: view.im, center_re: view.re, limit: 100, scale: Camera.step(view, test_size.height) }
}

test_grid : Lines.Grid({})
test_grid = Lines.uniform({ height: test_size.height, view: test_view(0), width: test_size.width, words: {} })

test_want : F64, F64 -> Lines.Want
test_want = |first, last| { first: test_view(first), grain: 1, height: test_size.height, last: test_view(last), most: 100000, n_word: 1, room: 100000, stride: 4, width: test_size.width }

next_of : Lines.Grid({}), Lines.Want -> { grid : Lines.Grid({}), pixels : U32 }
next_of = |grid, want|
	match Lines.plan(grid, want) {
		Some(next) => { grid: { columns: next.columns, rows: next.rows, view: want.first, words: {} }, pixels: next.pixels }
		None => { grid, pixels: 0 }
	}

rising : List(F64) -> Bool
rising = |lines| lines.drop_first(1).map_with_index(|at, i| at > (lines.get(i) ?? 1.0e9)).all(|b| b)

# A grid of a picture is good for its view, and nothing is solved.
expect Lines.plan(test_grid, test_want(0, 0)) == None and Lines.covers(test_grid, test_view(0), 64, 48, 1.01) and !Lines.covers(test_grid, test_view(0.1), 64, 48, 1.5)

# A zoom out by a third of an octave keeps the old pixels: the new grid covers the view, its lines are in order,
# and only the ring is new, as many pixels as it has.
expect {
	next = next_of(test_grid, test_want(0.333, 0.333))
	all = (next.grid.columns.len() * next.grid.rows.len()).to_u32_wrap()
	Lines.covers(next.grid, test_view(0.333), 64, 48, 1.02) and rising(next.grid.columns) and rising(next.grid.rows)
		and next.pixels * 100 > all * 30 and next.pixels * 100 < all * 45
}

# With less time the new lines are farther apart, never more pixels than wanted, and the view is covered still.
expect {
	want = { ..test_want(0.5, 0.5), most: 700 }
	next = next_of(test_grid, want)
	next.pixels <= 700 and next.pixels > 200 and Lines.covers(next.grid, want.first, 64, 48, 4) and !Lines.covers(next.grid, want.first, 64, 48, 1.5)
}

# A zoom in puts lines between the old ones where the gaps are too wide, and keeps the old ones: an octave is three quarters new.
expect {
	next = next_of(test_grid, { ..test_want(-1, -1), grain: 1 })
	all = (next.grid.columns.len() * next.grid.rows.len()).to_u32_wrap()
	Lines.covers(next.grid, test_view(-1), 64, 48, 1.01) and rising(next.grid.columns) and next.pixels * 100 > all * 70 and next.pixels * 100 < all * 80
}

# Zooming out for 4 octaves in steps, each grid from the one before: every view is covered, and an octave costs about
# 2 ln 2 = 1.39 surfaces, the price of a ring at the scale of each frame.
expect {
	var $grid = test_grid
	var $solved = 0.U32
	var $good = Bool.True
	for i in 1.U32..=16 {
		at = i.to_f64() * 0.25
		next = next_of($grid, test_want(at, at))
		$grid = next.grid
		$solved = $solved + next.pixels
		$good = $good and Lines.covers($grid, test_view(at), 64, 48, 2.01) and rising($grid.columns)
	}
	share = $solved.to_f64() / (3072.0 * 4)
	$good and share > 1 and share < 1.6
}

# The tables say where a pixel is among the lines: the line places, looked up, are the pixels again. A
# pixel off the grid has none.
expect {
	grid = next_of(test_grid, test_want(0.4, 0.4)).grid
	words = Cpu.words_of(Lines.looks(grid, test_view(0.4), 64, 48))
	at = |i| F32.from_bits(words.get(i) ?? 0).to_f64()
	line = |i| grid.columns.get(i) ?? 0
	there = List.repeat({}, 64).map_with_index(|_, x| (x, at(4 + x * 2))).all(
		|(x, g)| {
			i = g.floor_to_i64_try() ?? 0
			low = line(i.to_u64_wrap())
			high = line((i + 1).to_u64_wrap())
			back = if (high > low) low + (high - low) * (g - i.to_f64()) else low
			g >= 0 and (back + 32 - x.to_f64()).abs() < 0.76
		},
	)
	beyond = Cpu.words_of(Lines.looks(test_grid, test_view(1), 64, 48))
	there and words.len().to_u64() * 4 == Lines.looks_size(64, 48) and F32.from_bits(beyond.get(4) ?? 0) < 0 and F32.from_bits(beyond.get(4 + 63 * 2) ?? 0) < 0
}

shallow_view : F64 -> Orbit.View
shallow_view = |octaves| {
	step = FloatExp.from_f64(0.01 * (2.0.F64).pow(octaves))
	{ center_im: Camera.number(0.131, 3), center_re: Camera.number(-0.743, 3), limit: 60, scale: step }
}

direct_params : F64 -> Math.DirectParams
direct_params = |octaves| {
	view = shallow_view(octaves)
	{ block: 1, chunk: 60, ci: view.center_im.to_f64().to_f32_wrap(), cr: view.center_re.to_f64().to_f32_wrap(), fresh: 1, height: 48, limit: 60, off_x: 0, off_y: 0, step: view.scale.to_f64().to_f32_wrap(), width: 64 }
}

# The word of the point at this place, on its own.
solved_at : F64, F64, F64 -> U32
solved_at = |octaves, x, y| {
	p = direct_params(octaves)
	s = Math.direct_run(p, { done: 0, n: 0, zi: 0, zr: 0 }, p.cr + x.to_f32_wrap() * p.step, p.ci - y.to_f32_wrap() * p.step)
	Math.outcome(s.done, s.n)
}

solved_grid : List(F64), List(F64), F64 -> List(U32)
solved_grid = |columns, rows, octaves| rows.fold([], |out, y| out.concat(columns.map(|x| solved_at(octaves, x, y))))

# The steps and the weave give the next grid: a pixel on two old lines is the old one, each other pixel is the
# point at its place, for a zoom out and a zoom in.
expect [0.4.F64, -0.7].all(
	|to| {
		old = Lines.uniform({ height: 48, view: shallow_view(0), width: 64, words: {} })
		old_words = solved_grid(old.columns, old.rows, 0)
		want = { first: shallow_view(to), grain: 1, height: 48, last: shallow_view(to), most: 100000, n_word: 1, room: 100000, stride: 4, width: 64 }
		match Lines.plan(old, want) {
			None => Bool.False
			Some(next) => {
				cells = Cpu.Buf.from_list(Cpu.words_of(next.cells))
				none = Cpu.Buf.from_list(List.repeat({ done: 0, n: 0, zi: 0, zr: 0 }, next.pixels.to_u64()))
				params = Cpu.Buf.from_list([direct_params(to)])
				var $states = []
				for i in 0.U32..<next.pixels {
					s = Lines.direct(i, { cells, params, state: none })
					$states = $states.concat([s.done, s.n, s.zi.to_bits(), s.zr.to_bits()])
				}
				inputs = { map: Cpu.Buf.from_list(Cpu.words_of(next.map)), old: Cpu.Buf.from_list(old_words), words: Cpu.Buf.from_list($states) }
				ratio = (2.0.F64).pow(0 - to)
				from = |lines, at| lines.map_with_index(|l, i| { i, off: (l * ratio - at).abs() }).keep_if(|l| l.off < 1.0e-6).first().map_ok(|l| l.i)
				var $good = Bool.True
				var $kept = 0
				var $y = 0.U32
				for y in next.rows {
					var $x = 0.U32
					for x in next.columns {
						word = Lines.weave($y * next.columns.len().to_u32_wrap() + $x, inputs)
						wanted = match (from(old.columns, x), from(old.rows, y)) {
							(Ok(c), Ok(r)) => {
								$kept = $kept + 1
								old_words.get(r * 64 + c) ?? 0
							}
							_ => solved_at(to, x, y)
						}
						$good = $good and word == wanted and word != 0
						$x = $x + 1
					}
					$y = $y + 1
				}
				$good and $kept > 500 and next.pixels > 500
			}
		}
	},
)

# A grid with a line for each pixel looks like the same words as a layer of `Math.colour`, and `lay` gives the words back.
expect {
	grid = Lines.uniform({ height: 48, view: shallow_view(0), width: 64, words: {} })
	words = solved_grid(grid.columns, grid.rows, 0)
	bytes = Render.scene_bytes({ layers: [{ height: 48, view: shallow_view(0), width: 64, words: {} }], main: None }, shallow_view(0), 64, 48, Full)
	layer = Cpu.word_bytes(words)
	pixels = 64.U64 * 48
	as_layer = Cpu.colour({ layers: [layer], params: bytes, words: layer }, pixels)
	buf = Cpu.Buf.from_list(words)
	zero = Cpu.Buf.from_list(List.repeat(0.U32, pixels))
	looks = Cpu.Buf.from_list(Cpu.words_of(Lines.looks(grid, shallow_view(0), 64, 48)))
	no_layers = Render.scene_bytes({ layers: [], main: None }, shallow_view(0), 64, 48, Full)
	params = Cpu.Buf.from_list([0, 1, 2, 3, 4, 5].map(|i| Cpu.grid_params(no_layers.sublist({ start: i * 48, len: 48 }))))
	byte = |v| (v * 255 + 0.5).to_u32_wrap().to_u8_wrap()
	List.repeat({}, pixels).map_with_index(|_, i| i).all(
		|i| {
			at = i.to_u32_wrap()
			c = Lines.colour(at, { layer1: zero, layer2: zero, layer3: zero, layer4: zero, layer5: zero, lines: buf, looks, params })
			word = Lines.lay(at, { layer1: zero, layer2: zero, layer3: zero, layer4: zero, lines: buf, looks, params })
			as_layer.sublist({ start: i * 4, len: 3 }) == [byte(c.r), byte(c.g), byte(c.b)] and word == (words.get(i) ?? 0)
		},
	)
}
