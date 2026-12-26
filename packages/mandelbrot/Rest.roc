import bigfloat.BigFloat
import core.GpuDevice
import floatexp.FloatExp
import Orbit
import Render

## The iteration limit of a picture at rest: it doubles while that frees pixels. A round resumes
## the pixels that reached the limit (`Render.move!` onto the same view with the higher one) and
## draws them. It does not resume what the kernels have proved inside (`Math.interior`, or a `z`
## that came back). It goes on to the next round while more than 1 pixel in 10000 left the disk, up
## to 16 times the limit of the depth and 20000.
Rest :: [].{

	## The highest limit at rest of a view whose depth gives `base`.
	most : U32 -> U32
	most = |base| base.times_wrap(16).min(20000).max(base)

	## The limit that the picture of a view at `pixel` starts with: that of the depth, or the
	## highest that one of the grids `seen` reached (the views of the pictures and levels that show
	## a part of it) at this pixel size, so that a pan, or the way back, does not take back what
	## the rounds freed.
	start : U32, FloatExp, List(Orbit.View) -> U32
	start = |base, pixel, seen|
		seen.fold(
			base,
			|limit, view| if (view.scale == pixel) limit.max(view.limit.min(Rest.most(base))) else limit,
		)

	## Whether `count` of `pixels` is enough for a round: more than 1 in 10000.
	worth : U32, U32 -> Bool
	worth = |count, pixels| count.to_u64() * 10000 > pixels.to_u64()

	## The limit of the next round after `limit`, or `limit` when there is none.
	higher : U32, U32 -> U32
	higher = |limit, base| limit.times_wrap(2).min(Rest.most(base)).max(limit)

	## The rounds of a `picture` that `refine!` has finished. `spare`: a buffer of a layer
	## (`move!`). `bytes`: the orbit for a limit, with at least as many points as the picture's
	## unless it left the disk (empty for `Direct`). `keep!` gets the picture, the spare buffer
	## and the times after `times`, after each step that changes them.
	deepen! : g, Render.Target(GpuDevice.Surface), Render.Picture(GpuDevice.Buffer), GpuDevice.Buffer, { base : U32, look : Render.Look, pace : Render.Pace, times : Render.Times }, (U32 => Try(Render.Bytes, [Canceled, Invalid(Str), ..e])), (Render.Picture(GpuDevice.Buffer), GpuDevice.Buffer, Render.Times => {}) => Try({ picture : Render.Picture(GpuDevice.Buffer), spare : GpuDevice.Buffer, times : Render.Times }, [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(e)]
	deepen! = |gpu, target, picture, spare, { base, look, pace, times }, bytes!, keep!| {
		var $picture = picture
		var $spare = spare
		var $times = times
		pixels = picture.width * picture.height
		if Rest.higher(picture.view.limit, base) <= picture.view.limit {
			return Ok({ picture: $picture, spare: $spare, times: $times })
		}
		var $escaped = Render.escaped!(gpu, picture)?
		var $going = Rest.worth(pixels - $escaped, pixels)
		while $going {
			limit = Rest.higher($picture.view.limit, base)
			use = bytes!(limit)?
			view = $picture.view
			next = { ..$picture, points: Orbit.count(use.orbit), view: { ..view, limit } }
			moved = Render.move!(gpu, $picture, Render.alone($picture), None, next, $spare)?
			keep!(moved.picture, moved.spare, $times)
			before = $times
			free = moved.spare
			done = Render.refine!(gpu, target, moved.picture, { look, orbit: use.orbit, pace, plain: use.plain, series: use.series, table: use.table }, |p, t| keep!(p, free, Rest.added(before, t)))?
			$picture = done.picture
			$spare = free
			$times = Rest.added(before, done.times)
			escaped = Render.escaped!(gpu, $picture)?
			$going = Rest.worth(escaped.minus_wrap($escaped), pixels) and Rest.higher(limit, base) > limit
			$escaped = escaped
		}
		Ok({ picture: $picture, spare: $spare, times: $times })
	}

	## The times of two `refine!` of one picture.
	added : Render.Times, Render.Times -> Render.Times
	added = |a, b| { chunk: b.chunk, count: a.count + b.count, left: b.left, passes: a.passes + b.passes, show: a.show + b.show, step: a.step + b.step }
}

expect [300, 1100, 4900, 20000].map(Rest.most) == [4800, 17600, 20000, 20000]

# 1080p: 207 pixels are 1 in 10000.
expect !Rest.worth(207, 2073600) and Rest.worth(208, 2073600) and !Rest.worth(0, 100) and Rest.worth(1, 100)

# At most 4 rounds, and not past 20000.
expect {
	var $limit = 300
	var $rounds = 0
	while Rest.higher($limit, 300) > $limit {
		$limit = Rest.higher($limit, 300)
		$rounds = $rounds + 1
	}
	$rounds == 4 and $limit == 4800 and Rest.higher(9800, 4900) == 19600 and Rest.higher(19600, 4900) == 20000
}

# The view of a grid of this pixel size whose rounds reached `limit`.
reached : FloatExp, U32 -> Orbit.View
reached = |scale, limit| { center_im: BigFloat.zero(1), center_re: BigFloat.zero(1), limit, scale }

# The highest limit that was reached at this pixel size, not one of another size, and 16 times
# that of the depth is the most.
expect {
	at = { m: 1, e: -8 }
	seen = [reached(at, 600), reached({ m: 1, e: -9 }, 2000), reached(at, 1200), reached(at, 900)]
	(Rest.start(300, at, seen), Rest.start(50, at, seen), Rest.start(1500, at, seen), Rest.start(300, at, [])) == (1200, 800, 1500, 300)
}
