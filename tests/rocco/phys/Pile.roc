import core.Io
import core.View
import phys.Phys
import phys.Wire
import phys_worker.Service
import rocco.RoccoWorker

## The CPU physics service of the adapter (`RoccoWorker.phys`, a `Worker.forking` service) on a
## pile that forks each step: 160 stacks of 4 boxes on a mesh floor, with kicks and pushes. The
## button `#phys` opens the service, sends `steps` batches and checks each answer against the
## sequential path in Roc (`Service.step`, no fork). tests/rocco/phys/phys_fork.scm and
## phys_fork_one.scm (DVUI, pool 4 and 1) and tests/rocco/phys/web.mjs (web, pool 1 and 4).
##
## The log line: "phys: N same D differ, parts P/3, hash H". `parts`: at 3 of the steps, the
## step in parts of `Service.begin` (the first bounds of a pool) has 2 parts or more. `hash`
## is a hash of every answer, the same bytes on every host and for every pool size.
Pile := [].{

	Model : { log : List(Str) }

	init : {} -> Pile.Model
	init = |{}| { log: [] }

	## The button and the log in a `column` element with the log in a `line` element.
	view_of : Str, Str -> View(Pile.Model)
	view_of = |column, line|
		View.el(
			column,
			[],
			[
				button("phys", phys!),
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)
}

steps : U64
steps = 40

stacks : U64
stacks = 160

## A floor of 30 by 30 m at y 0, mesh 1.
floor : { id : U32, points : List({ x : F32, y : F32, z : F32 }), triangles : List(U32) }
floor = {
	id: 1,
	points: [{ x: -15.0, y: 0.0, z: -15.0 }, { x: 15.0, y: 0.0, z: -15.0 }, { x: 15.0, y: 0.0, z: 15.0 }, { x: -15.0, y: 0.0, z: 15.0 }],
	triangles: [0, 2, 1, 0, 3, 2],
}

pose : F32, F32, F32 -> Phys.Pose
pose = |x, y, z| { x, y, z, qx: 0.0, qy: 0.0, qz: 0.0, qw: 1.0 }

## Box i: stack i // 4 of a grid of 16 by 10, box i % 4 of it, resting on the box below.
box : U64 -> Phys.Spec
box = |i| {
	col = i // 4
	x = (col % 16).to_f32() * 1.2 - 9.0
	z = (col // 16).to_f32() * 1.2 - 6.0
	y = 0.5 + (i % 4).to_f32()
	{ kind: Dynamic, shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), material: 0, layer: 1, mask: 1, report: i % 7 == 0, bullet: False, at: pose(x, y, z) }
}

## Batch 1: the setup, the floor (slot 0) and the boxes (slots 1 on). Batch n: a kick and a
## push on boxes that change with n.
batch_of : U64 -> List(U8)
batch_of = |n|
	if n == 1 {
		config = { ..Phys.config((stacks * 4 + 64).to_u32_wrap()), hash_every: 1 }
		var $b = Wire.put_setup(Wire.put_batch_head([], 1, 0), config)
		$b = Wire.put_spawn($b, 0, 0, { kind: Static, shape: Mesh(1), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: pose(0.0, 0.0, 0.0) })
		var $i = 0.U64
		while $i < stacks * 4 {
			$b = Wire.put_spawn($b, ($i + 1).to_u32_wrap(), 0, box($i))
			$i = $i + 1
		}
		$b
	} else {
		head = Wire.put_batch_head([], n, 0)
		kicked = (1 + (n * 37) % (stacks * 4)).to_u32_wrap()
		pushed = (1 + (n * 101) % (stacks * 4)).to_u32_wrap()
		b = Wire.put_drive(head, pushed, 0, Push({ fx: 30.0, fy: 0.0, fz: -10.0 }))
		if n % 5 == 0 Wire.put_drive(b, kicked, 0, Kick({ ix: 1.0, iy: 3.0, iz: 0.5 })) else b
	}

hash_of : U64, List(U8) -> U64
hash_of = |h, bytes| bytes.fold(h, |a, b| (a * 131 + b.to_u64()) % 1_000_000_007)

# The answer of one batch from the service on port `id`.
call! : Io(Pile.Model), U32, List(U8) => Try(List(U8), Str)
call! = |io, id, bytes| {
	a = io.op!(152, id.to_u64(), "", bytes)
	if (a.status == 200) Ok(a.body) else Err("status ${a.status.to_str()} ${a.text}")
}

phys! : Io(Pile.Model) => Try({}, [Canceled])
phys! = |io| {
	start = Service.start_bytes([floor])
	line =
		match RoccoWorker.open!(io, RoccoWorker.phys, start) {
			Ok(id) => {
				var $s = Service.start(start) ?? crash "phys: the start bytes are not a mesh list"
				var $same = 0.U64
				var $differ = 0.U64
				var $parts = 0.U64
				var $h = 7.U64
				var $why = ""
				var $n = 1.U64
				while $n <= steps and $why == "" {
					batch = batch_of($n)
					if $n == 10 or $n == 25 or $n == 40 {
						(_, _, ps) = Service.begin($s, batch)
						if ps.len() >= 2 {
							$parts = $parts + 1
						}
					}
					(s2, want) = $s.step(batch)
					$s = s2
					match call!(io, id, batch) {
						Ok(got) => {
							if got == want {
								$same = $same + 1
							} else {
								$differ = $differ + 1
							}
							$h = hash_of($h, got)
						}
						Err(why) => {
							$why = why
						}
					}
					$n = $n + 1
				}
				if $why == "" "phys: ${$same.to_str()} same ${$differ.to_str()} differ, parts ${$parts.to_str()}/3, hash ${$h.to_str()}" else "phys: ${$why}"
			}
			Err(why) => "phys: ${why}"
		}
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

button : Str, (Io(Pile.Model) => Try({}, [Canceled])) -> View(Pile.Model)
button = |id, task!|
	View.el(
		"button",
		[
			Static("id", id),
			On(
				"click",
				0,
				With(
					|s, _, _, _, ctx| {
						ctx.run!(task!)
						s
					},
				),
			),
		],
		[View.text(id)],
	)
