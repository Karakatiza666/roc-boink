import core.Encoder
import core.GpuDevice
import Camera
import Cpu
import Math
import Render
import Sampler
import Series

## The self-check of a picture at rest: three of its rows are solved again with nothing skipped
## (no approximation table, no series) and compared with the pixels of the picture. Many pixels
## near the set hang on the last bits of the arithmetic and differ between any two right
## computations, so the rows are solved twice more, moved by about 1/256 of a pixel, and only the
## pixels count on which these three agree (`tally`). `tests/mandelbrot/check.roc` measures the
## bound of `wrong`.
Check :: [].{

	## Of the steady pixels of the rows, those that the picture has another outcome for.
	Tally : { bad : U32, seen : U32 }

	## The rows, from the top: at a quarter, half and three quarters of the height.
	rows : U32 -> List(U32)
	rows = |height| [1.U64, 2, 3].map(|k| (height.to_u64() * k // 4).to_u32_wrap())

	## The two moves of the solves beside the one in place, in pixels.
	moves : List({ x : F32, y : F32 })
	moves = [{ x: 0.00390625, y: 0.001953125 }, { x: -0.001953125, y: -0.00390625 }]

	## Whether `picture` skipped iterations: with a table, or with a start of the series. (The
	## kernel of the table and the F32 kernel take no series: `Render.sources!`.)
	skips : Render.Picture(b), Render.Bytes -> Bool
	skips = |picture, bytes| {
		view = picture.view
		picture.kind == Perturb
			and (!bytes.table.is_empty()
				or (view.scale.e >= -60 and Series.start(bytes.series, { limit: view.limit, reach: Camera.reach(view.scale, picture.width, picture.height, picture.offset), step: view.scale }).skip > 0))
	}

	## What the states of `Kernels.perturb` show, one word a pixel (`Math.outcome`).
	words : List(U8) -> List(U32)
	words = |states| Cpu.perturb_states(states).map(|s| Math.outcome(s.done, s.n))

	## `truth`: a row solved with nothing skipped; `moved`: the same, moved a little; `shown`: the
	## row of the picture. A pixel is steady when each `moved` word is within 1/16 of an iteration
	## of `truth`, and bad when `shown` is an iteration or more away, or inside in one only.
	tally : { moved : List(List(U32)), shown : List(U32), truth : List(U32) } -> Check.Tally
	tally = |{ moved, shown, truth }|
		truth.fold_with_index(
			{ bad: 0.U32, seen: 0.U32 },
			|sum, a, i| {
				if !moved.all(|row| !apart(a, row.get(i) ?? 0, 4096)) {
					return sum
				}
				{ bad: if (apart(a, shown.get(i) ?? 0, 65536)) sum.bad + 1 else sum.bad, seen: sum.seen + 1 }
			},
		)

	added : Check.Tally, Check.Tally -> Check.Tally
	added = |a, b| { bad: a.bad + b.bad, seen: a.seen + b.seen }

	## More than 4 bad pixels, and more than 1 in 200 of the steady ones. Sound tables and series
	## had 1 of 4893 at most, ones that damage the picture 32 of 4896 and more
	## (`tests/mandelbrot/check.roc`).
	wrong : Check.Tally -> Bool
	wrong = |t| t.bad > 4 and t.bad.to_u64() * 200 > t.seen.to_u64()

	## The tally of a finished `picture` of `Perturb`. `bytes` is its orbit. Each dispatch is a
	## short piece (`Sampler.Pace`), and only `tiles` are written, so a task that is canceled leaves
	## the picture whole.
	run! : g, Render.Picture(GpuDevice.Buffer), Render.Bytes, Render.Tiles(GpuDevice.Buffer), Sampler.Pace, (List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e])) => Try(Check.Tally, [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(e)]
	run! = |gpu, picture, bytes, tiles, pace, place!| {
		width = picture.width.to_u64()
		sources = Render.sources!(gpu, picture, { ..bytes, series: [], table: [] })?
		var $turns = pace.turns.max(8)
		var $tally = { bad: 0, seen: 0 }
		for row in Check.rows(picture.height) {
			shown = Check.words(gpu.read!(picture.room.now, row.to_u64() * width * 24, width * 24)?)
			var $solved = []
			for by in [{ x: 0, y: 0 }].concat(Check.moves) {
				done = solve!(gpu, Sampler.tile(picture, { from: 0, height: 1, rows: 1, top: row }, by, tiles), sources, { ..pace, turns: $turns }, place!)?
				$turns = done.turns
				$solved = $solved.append(Check.words(gpu.read!(done.states, 0, width * 24)?))
			}
			$tally = Check.added($tally, Check.tally({ moved: $solved.drop_first(1), shown, truth: $solved.get(0) ?? [] }))
		}
		Ok($tally)
	}
}

# Whether two words differ: one is inside only, or they are `by` or more apart.
apart : U32, U32, U32 -> Bool
apart = |a, b, by| (a == Math.inside) != (b == Math.inside) or (if (a > b) a - b else b - a) >= by

# All turns of `tile` from nothing, in pieces: its states, and the turns of its last piece.
solve! : g, Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), Sampler.Pace, (List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e])) => Try({ states : GpuDevice.Buffer, turns : U32 }, [Canceled, Invalid(Str), ..e])
	where [g.Render.Compute(e)]
solve! = |gpu, tile, sources, pace, place!| {
	now! = pace.now!
	var $tile = tile
	var $part = First
	var $left = tile.view.limit
	var $turns = pace.turns
	while $left > 0 {
		turns = $turns.min($left)
		params = place!(Render.step_bytes($tile, sources, turns, $part))?
		start = now!()
		$tile = Render.piece!(gpu, $tile, sources, params)?
		$turns = Sampler.next_turns(pace.ms, turns, now!() - start)
		$part = Next
		$left = $left - turns
	}
	Ok({ states: $tile.room.now, turns: $turns })
}

expect Check.rows(1080) == [270, 540, 810] and Check.rows(32) == [8, 16, 24] and Check.rows(1) == [0, 0, 0]

# Pixel 0 is good and 1 bad. 2 is not steady (a move changes it), 3 is inside in `shown` only, 4 is
# half an iteration off, which is not bad, and a move of less than 1/16 keeps it steady.
expect {
	truth = [1000000, 1000000, 1000000, 1000000, 1000000]
	moved = [[1000000, 1000000, 1005000, 1000000, 1004000], [1000000, 1000000, 1000000, 1000000, 996000]]
	shown = [1000000, 1065536, 2000000, Math.inside, 1032768]
	Check.tally({ moved, shown, truth }) == { bad: 2, seen: 4 }
}

expect !Check.wrong({ bad: 4, seen: 10 }) and Check.wrong({ bad: 5, seen: 10 }) and !Check.wrong({ bad: 25, seen: 5000 }) and Check.wrong({ bad: 26, seen: 5000 })

expect Check.words(Cpu.word_bytes([1, 0, 0, 0, 0, 77, 2, 0, 0, 0, 0, 77, 0, 0, 0, 0, 0, 77])) == [77, Math.inside, 0]
