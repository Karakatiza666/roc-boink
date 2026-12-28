import core.Encoder
import core.GpuDevice
import Cpu
import Kernels
import Render
import Samples

## The loop of the samples of a finished picture (`Samples`), generic over a GPU handle as `Render`.
## It writes only its sums and the tiles, never the picture, and each dispatch is short: a task that is
## canceled leaves the picture whole, and the next one waits for one piece.
Sampler :: [].{

	## The sums of the strips of a surface, each of at most `capacity` pixels. A new sum goes into
	## `spare`, and the buffer of the old one is the spare one then.
	Sums(b) : { all : List(b), capacity : U32, spare : b }

	## Sums for strips of up to `pixels` pixels (`Samples.strip_pixels`): 40 bytes a pixel, so 10 for a
	## pixel of the surface.
	sums! : g, [Task, App, Surface(GpuDevice.Surface)], U32 => Try(Sampler.Sums(GpuDevice.Buffer), [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(e)]
	sums! = |gpu, owner, pixels| {
		options = { size: pixels.to_u64() * 8, usage: [Storage, CopySrc], owner }
		var $all = []
		for _ in 0.U32..<4 {
			$all = $all.append(gpu.buffer!(options)?)
		}
		spare = gpu.buffer!(options)?
		Ok({ all: $all, capacity: pixels, spare })
	}

	## The clock, and how the work is cut: pieces of about `ms` ms, the first one of `turns` turns.
	Pace : { ms : U64, now! : () => U64, turns : U32 }

	## The samples that the surface shows, and how many there will be.
	Progress : { shown : U32, wanted : U32 }

	## Add samples to a finished `picture` and show their mean after 2, 4, 8 and 16 of them.
	## `place!` puts the parameters of a step into a buffer (`Render.step_params` bytes). `told!`
	## gets the progress after each present. Nothing is done when the tiles or the sums are too small
	## for the surface. A picture that runs every iteration in floatexp stays the only sample, 1 of 1,
	## when the next one would take too long (`Samples.hopeless`).
	run! : g, Render.Target(GpuDevice.Surface), Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), { sums : Sampler.Sums(GpuDevice.Buffer), tiles : Render.Tiles(GpuDevice.Buffer) }, Sampler.Pace, (List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e])), (Sampler.Progress => {}) => Try({}, [Canceled, Invalid(Str), ..e])
		where [g.Render.Compute(e)]
	run! = |gpu, target, picture, sources, { sums, tiles }, pace, place!, told!| {
		if !Sampler.fits(picture, tiles, sums) {
			return Ok({})
		}
		flat = gpu.pipeline!(Kernels.flat)?
		gather = gpu.pipeline!(Kernels.gather)?
		resolve = gpu.pipeline!(Kernels.resolve)?
		upload! = |p| gpu.upload!({ usage: [Storage], owner: Task }, Cpu.sample_params_bytes(p))
		all = Sampler.params(picture)
		now! = pace.now!
		strips = Samples.strips(picture.height)
		var $spare = sums.spare
		var $sums = []
		# What each strip needs in every sample, and the turns of its first piece: the last sample
		# tells them.
		var $parts = []
		var $i = 0.U64
		# The picture is the first sample.
		for strip in strips {
			old = sums.all.get($i) ?? sums.spare
			own = upload!({ ..all, rows: strip.rows, top: strip.from })?
			Render.run!(gpu, gather, [own.id, old.id, picture.room.now.id, $spare.id], Render.grid(strip.rows * picture.width))?
			$sums = $sums.append($spare)
			$spare = old
			$parts = $parts.append({
				first: upload!({ ..all, rows: strip.height, top: strip.top })?,
				more: upload!({ ..all, count: 1, height: strip.height, rows: strip.rows, top: strip.from - strip.top })?,
				strip,
				turns: pace.turns,
			})
			$i = $i + 1
		}
		var $tiles = tiles
		var $wanted = Samples.most
		var $count = 1.U32
		unaided = sources.deep and sources.bla == 0
		while $count < $wanted {
			start = now!()
			$i = 0
			for part in $parts {
				piece = Sampler.tile(picture, part.strip, Samples.shift($count), $tiles)
				words = piece.width * piece.height * all.stride
				Render.run!(gpu, flat, [part.first.id, picture.room.now.id, piece.room.next.id], Render.grid(words))?
				begun = { ..piece, room: { ..piece.room, next: piece.room.now, now: piece.room.next } }
				done = pieces!(gpu, begun, sources, { ..pace, turns: part.turns }, place!)?
				$tiles = { ..$tiles, next: done.picture.room.next, now: done.picture.room.now }
				old = $sums.get($i) ?? $spare
				Render.run!(gpu, gather, [part.more.id, old.id, done.picture.room.now.id, $spare.id], Render.grid(part.strip.rows * picture.width))?
				$sums = $sums.set($i, $spare) ?? $sums
				$spare = old
				$parts = $parts.set($i, { ..part, turns: done.turns }) ?? $parts
				$i = $i + 1
				if unaided and $count == 1 and Samples.hopeless(now!() - start, $i, strips.len()) {
					told!({ shown: 1, wanted: 1 })
					return Ok({})
				}
			}
			$count = $count + 1
			if $count == 2 {
				$wanted = Samples.wanted(now!() - start)
			}
			if Samples.shows($count) {
				shown = upload!({ ..all, count: $count, rows: Samples.strip_rows(picture.height) })?
				strip = |all_sums, other, i| (all_sums.get(i) ?? other).id
				Render.run!(gpu, resolve, [shown.id, strip($sums, $spare, 0), strip($sums, $spare, 1), strip($sums, $spare, 2), strip($sums, $spare, 3), target.surface.id], Render.grid(target.width * target.height))?
				gpu.frame!(target.surface)?
				told!({ shown: $count, wanted: $wanted })
			}
		}
		Ok({})
	}

	## Whether the buffers hold the strips of a surface of this size.
	fits : { height : U32, width : U32, .. }, Render.Tiles(b), Sampler.Sums(b) -> Bool
	fits = |size, tiles, sums| tiles.capacity >= Samples.tile_pixels(size) and sums.capacity >= Samples.strip_pixels(size)

	## The parameters of the kernels for all of a picture, with no sample in the sum.
	params : Render.Picture(b) -> Samples.Params
	params = |picture| {
		(n_word, stride) = if (picture.kind == Perturb) (5, 6) else (1, 4)
		{ count: 0, height: picture.height, limit: picture.view.limit, n_word, rows: picture.height, stride, top: 0, width: picture.width }
	}

	## The tile of a strip of `picture`, moved by a part of a pixel, right and up.
	tile : Render.Picture(b), Samples.Strip, { x : F32, y : F32 }, Render.Tiles(b) -> Render.Picture(b)
	tile = |picture, strip, by, tiles| {
		half = |n| n.to_f32() * 0.5
		# From the middle of the picture up to the middle of the tile.
		up = half(picture.height) - strip.top.to_f32() - half(strip.height)
		{
			..picture,
			block: 1,
			height: strip.height,
			offset: { x: picture.offset.x + by.x, y: picture.offset.y + (up + by.y) },
			room: { capacity: tiles.capacity, next: tiles.next, now: tiles.now, under: tiles.now },
		}
	}

	## The turns of the piece after one of `turns` turns that took `took` ms, for pieces of `ms` ms: at most
	## 4 times as many, and as many as that after a short one, whose time is mostly the wait.
	next_turns : U64, U32, U64 -> U32
	next_turns = |ms, turns, took| {
		most = turns.min(100_000_000) * 4
		if (took * 3 <= ms) most else (turns.to_u64() * ms // took).to_u32_wrap().max(8).min(most)
	}
}

# All turns of a tile from its first states, in pieces. `turns`: for the first piece of the next sample.
pieces! : g, Render.Picture(GpuDevice.Buffer), Render.Sources(GpuDevice.Buffer, Encoder.Pipeline), Sampler.Pace, (List(U8) => Try(GpuDevice.Buffer, [Canceled, Invalid(Str), ..e])) => Try({ picture : Render.Picture(GpuDevice.Buffer), turns : U32 }, [Canceled, Invalid(Str), ..e])
	where [g.Render.Compute(e)]
pieces! = |gpu, begun, sources, pace, place!| {
	now! = pace.now!
	var $picture = begun
	var $left = begun.view.limit
	var $turns = pace.turns.max(8)
	var $first = 0.U32
	while $left > 0 {
		turns = $turns.min($left)
		bytes = place!(Render.step_bytes($picture, sources, turns, Next))?
		start = now!()
		$picture = Render.piece!(gpu, $picture, sources, bytes)?
		$turns = Sampler.next_turns(pace.ms, turns, now!() - start)
		if $first == 0 {
			$first = $turns
		}
		$left = $left - turns
	}
	Ok({ picture: $picture, turns: $first })
}

# A short piece is followed by a longer one, a long one by a shorter one.
expect Sampler.next_turns(8, 100, 0) == 400 and Sampler.next_turns(8, 100, 2) == 400 and Sampler.next_turns(8, 100, 4) == 200 and Sampler.next_turns(8, 100, 16) == 50 and Sampler.next_turns(8, 10, 100) == 8

# Pixel (0, 0) of a tile is pixel (0, `top`) of the picture, for even and odd heights: its place in
# the plane, in pixels above the anchor, as the step kernels take it.
expect [30.U32, 31, 140, 1083].all(
	|height| {
		place = |rows, offset, y| rows.to_f32() * 0.5 - y.to_f32() - 0.5 + offset
		Samples.strips(height).all(
			|strip| {
				rows = strip.height
				off = height.to_f32() * 0.5 - strip.top.to_f32() - rows.to_f32() * 0.5
				place(rows, off, 0.U32) == place(height, 0, strip.top)
			},
		)
	},
)
