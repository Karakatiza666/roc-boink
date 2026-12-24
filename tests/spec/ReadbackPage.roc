import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The frame loop spec app (tests/spec/specs/gpu_readback.scm): a `game` whose turns send command
# lists, read their answers in later turns, and write one result line. #start opens the device
# and makes the buffer and the pipeline (a task); the loop then runs 27 vsync turns after that:
#   1 to 20  write k into the buffer, double it, read it (tag 1, the stamp is the frame): every
#            answer comes once, in order, with the value 2 k and the frame of its list
#   21       write 7, read (tag 2), then a dispatch with a stale handle: the list does not run,
#            `CommandInvalid` names record 2, the read answers 9
#   22       read (tag 3): 40, so the write of turn 21 did not land
#   23       a `Post` to a port that is not open: its mail answer is 12 (3 on a host with no services)
#   24       an indirect draw: `Unsupported` that names command 0
#   25       a pass with a depth texture of another size than its target: `PassInvalid`
# The first arrival turn sends a render pass: `CommandInvalid` names record 0 (no render pass in
# an arrival turn). Then the loop is `Idle`. The task copies the result into the page (frames do not
# refresh the view).
ReadbackPage :: [].{
	Game : {
		gpu : [Waiting, Ready(GpuDevice.Buffer, Gpu.Pipeline, GpuDevice.Texture, GpuDevice.Texture)],
		pass_invalid : U64,
		started : Bool,
		base : U64,
		next : U64,
		reads : U64,
		values_ok : Bool,
		frames_ok : Bool,
		invalid : List(U32),
		unrun : Str,
		kept : Str,
		mail : Str,
		render : Str,
		arrivals : U64,
		arrival_sent : Bool,
		list : List(U8),
		run : [Continue, Idle],
		result : Str,
	}

	Model : { game : Game, shown : Str }


	game : Frame.Loop(ReadbackPage.Model)
	game = Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| {
		game: { gpu: Waiting, started: Bool.False, base: 0, next: 0, reads: 0, values_ok: Bool.True, frames_ok: Bool.True, invalid: [], unrun: "none", kept: "none", mail: "none", render: "none", pass_invalid: 0, arrivals: 0, arrival_sent: Bool.False, list: [], run: Continue, result: "" },
		shown: "",
	}

	u32s : List(U32) -> List(U8)
	u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

	doubler : Gpu.Kernel
	doubler = {
		contract: 1,
		source: Str.join_with(
			[
				"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
				"@compute @workgroup_size(64)",
				"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
				"  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] * 2u; }",
				"}",
			],
			"\n",
		),
		entry: "main",
		workgroup: 64,
		bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
	}

	# A `DrawIndirect` header (0x010B, one word): a number that no host replays yet.
	indirect_op : U32
	indirect_op = 0x0001_010B

	# The answers and reports of a turn, into the state.
	take : Game, Frame.Input -> Game
	take = |w, i| {
		got = i.readbacks.fold(
			w,
			|g, a|
				if a.tag == 1 {
					value = i.readbacks.u32_at(a.at)
					in_order = a.stamp == g.next and a.status == 200
					{
						..g,
						next: g.next + 1,
						reads: g.reads + 1,
						values_ok: g.values_ok and in_order and value.to_u64() == 2 * (a.stamp - g.base),
						frames_ok: g.frames_ok and a.frame == a.stamp and a.frame <= i.frame,
					}
				} else if a.tag == 2 {
					{ ..g, unrun: a.status.to_str() }
				} else if a.tag == 3 {
					{ ..g, kept: if (a.status == 200) i.readbacks.u32_at(a.at).to_str() else "status ${a.status.to_str()}" }
				} else {
					g
				},
		)
		mailed = i.mail.fold(got, |g, a| { ..g, mail: a.status.to_str() })
		i.reports.fold(
			mailed,
			|g, r|
				match r {
					CommandInvalid(n, _) => { ..g, invalid: g.invalid.append(n) }
					Unsupported(t) => { ..g, render: "unsupported ${t.split_on(": ").first() ?? t}" }
					PassInvalid(_) => { ..g, pass_invalid: g.pass_invalid + 1 }
					_ => g
				},
		)
	}

	step : Game, Frame.Input -> Game
	step = |w0, i|
		match w0.gpu {
			Waiting => { ..w0, list: [] }
			Ready(b, p, picture, deep) => {
				w1 = if (w0.started) w0 else { ..w0, started: Bool.True, base: i.frame - 1, next: i.frame }
				w = take(w1, i)
				k = i.frame - w.base
				e = Encoder.new({})
				match i.turn {
					Arrival(_) =>
						if w.arrival_sent {
							{ ..w, arrivals: w.arrivals + 1, list: [] }
						} else {
							{ ..w, arrivals: w.arrivals + 1, arrival_sent: Bool.True, list: e.begin_pass(Image(picture), Keep, NoDepth).end_pass().bytes() }
						}
					Vsync =>
						if k <= 20 {
							{ ..w, list: e.write_buffer(b, 0, u32s([k.to_u32_wrap()])).dispatch(p, 1, 1).bind(b.id).read_buffer(b, 0, 4, { tag: 1, stamp: i.frame }).bytes() }
						} else if k == 21 {
							{ ..w, list: e.write_buffer(b, 0, u32s([7])).read_buffer(b, 0, 4, { tag: 2, stamp: 0 }).dispatch(p, 1, 1).bind(99999).bytes() }
						} else if k == 22 {
							{ ..w, list: e.read_buffer(b, 0, 4, { tag: 3, stamp: 0 }).bytes() }
						} else if k == 23 {
							{ ..w, list: e.post(1, 5, [1]).bytes() }
						} else if k == 24 {
							{ ..w, list: e.u32(indirect_op).bytes() }
						} else if k == 25 {
							{ ..w, list: e.begin_pass(Image(picture), Keep, Depth(deep, 1)).end_pass().bytes() }
						} else if k < 27 {
							{ ..w, list: [] }
						} else {
							invalid = if (w.invalid.contains(0) and w.invalid.contains(2)) "invalid 0 and 2" else "invalid ${Str.join_with(w.invalid.map(|n| n.to_str()), ",")}"
							result = Str.join_with(
								[
									"reads ${w.reads.to_str()} in order",
									if (w.values_ok) "values ok" else "values wrong",
									if (w.frames_ok) "frames ok" else "frames wrong",
									invalid,
									"read of a list that did not run ${w.unrun}",
									"kept ${w.kept}",
									"mail ${w.mail}",
									"render ${w.render}",
									"pass invalid ${w.pass_invalid.to_str()}",
									if (w.arrivals > 0) "arrival turns yes" else "arrival turns no",
								],
								"; ",
							)
							{ ..w, list: [], run: Idle, result }
						}
				}
			}
		}

	out : Game -> Frame.Out
	out = |w| {
		# A turn that waits for an answer asks for an arrival turn.
		waiting = match w.gpu {
			Ready(_, _, _, _) => w.reads < 20
			Waiting => Bool.False
		}
		{ commands: w.list, changed: 0, run: w.run, on_arrival: waiting }
	}

	start! : Io(Model) => Try({}, [Canceled])
	start! = |io|
		match GpuDevice.open!(io) {
			Ok(device) => {
				gpu = Gpu.on(device)
				made =
					match gpu.buffer!({ size: 4, usage: [Storage], owner: App }) {
						Ok(b) =>
							match gpu.pipeline!(doubler) {
								Ok(p) =>
									match device.texture!({ width: 4, height: 4, format: Rgba8, usage: [Target], owner: App }, []) {
										Ok(t) => device.texture!({ width: 8, height: 8, format: Depth32, usage: [Target], owner: App }, []).map_ok(|d| (b, p, t, d))
										Err(e) => Err(e)
									}
								Err(e) => Err(e)
							}
						Err(e) => Err(e)
					}
				match made {
					Ok((b, p, t, d)) => {
						io.write!(|m| { ..m, game: { ..m.game, gpu: Ready(b, p, t, d) } })
						wait!(io)
					}
					Err(Canceled) => Err(Canceled)
					Err(e) => {
						io.write!(|m| { ..m, shown: GpuDevice.message(e) })
						Ok({})
					}
				}
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				io.write!(|m| { ..m, shown: GpuDevice.message(e) })
				Ok({})
			}
		}

	# Copy the result of the loop into the page once it is there.
	wait! : Io(Model) => Try({}, [Canceled])
	wait! = |io| {
		var $result = ""
		var $left = 600
		while $result == "" and $left > 0 {
			io.sleep!(50)?
			$result = io.read!(|m| m.game.result)
			$left = $left - 1
		}
		shown = if ($result == "") "no result" else $result
		io.write!(|m| { ..m, shown })
		Ok({})
	}

	view : View(Model)
	view =
		el(
			"main",
			[],
			[
				el(
					"button",
					[
						attr("id", "start"),
						on_click_with(
							|m, ctx| {
								ctx.run!(start!)
								m
							},
						),
					],
					[text("start")],
				),
				el("p", [attr("id", "log")], [text_of(|m| m.shown)]),
			],
		)
}
