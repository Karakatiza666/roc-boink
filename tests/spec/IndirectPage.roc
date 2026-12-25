import core.App
import core.Ctx
import core.Encoder
import core.Gpu
import core.GpuDevice
import core.Io
import core.Render
import core.View
import html.Html exposing [attr, el, text_of]
import RenderPage

# The indirect spec app (tests/spec/specs/gpu_indirect.scm), in task lists:
#   #indirect  a kernel writes the arguments; an indirect dispatch writes a column number for
#              each of its 3 workgroups; a vertex shader reads those numbers from a storage
#              buffer, in a direct draw, an indirect draw and an indexed indirect draw
#   #errors    what the host refuses, and the last offset that fits in a 32 byte buffer
# A picture is row 0 of a 4 by 4 texture: an instance n is a red column at the number n.
IndirectPage :: [].{
	Model : RenderPage.Model

	init! : Str, Ctx(Model) => Model
	init! = |args, ctx| RenderPage.init!(args, ctx)

	# The words 4 to 6 (byte 16) are a dispatch of 3, 8 to 11 (byte 32) a draw of 6 vertices and 2
	# instances, 12 to 16 (byte 48) an indexed draw of 6 indices and 3 instances from index 6 with
	# the base vertex -12. The words 0 to 3 draw nothing, for a host that drops the offset.
	arguments : Gpu.Kernel
	arguments = {
		contract: 1,
		source: Str.join_with(
			[
				"@group(0) @binding(0) var<storage, read_write> a : array<u32>;",
				"@compute @workgroup_size(1)",
				"fn main() {",
				"  var w = array<u32, 17>(1u, 1u, 1u, 0u, 3u, 1u, 1u, 0u, 6u, 2u, 0u, 0u, 6u, 3u, 6u, 4294967284u, 0u);",
				"  for (var i = 0u; i < 17u; i = i + 1u) { a[i] = w[i]; }",
				"}",
			],
			"\n",
		),
		entry: "main",
		workgroup: 1,
		bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
	}

	mark : Gpu.Kernel
	mark = {
		contract: 1,
		source: Str.join_with(
			[
				"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
				"@compute @workgroup_size(1)",
				"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
				"  if (id.x < arrayLength(&v)) { v[id.x] = id.x + 1u; }",
				"}",
			],
			"\n",
		),
		entry: "main",
		workgroup: 1,
		bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
	}

	# A column of 1 by 4 pixels for each instance, at the number that the storage buffer holds.
	columns : Render.Shape
	columns = {
		contract: 1,
		source: Str.join_with(
			[
				"@group(0) @binding(0) var<storage, read> at : array<u32>;",
				"@vertex fn vs(@builtin(vertex_index) i : u32, @builtin(instance_index) n : u32) -> @builtin(position) vec4<f32> {",
				"  var c = array<vec2<f32>, 6>(vec2<f32>(0.0, 0.0), vec2<f32>(1.0, 0.0), vec2<f32>(0.0, 1.0), vec2<f32>(0.0, 1.0), vec2<f32>(1.0, 0.0), vec2<f32>(1.0, 1.0));",
				"  return vec4<f32>((f32(at[n]) + c[i].x) * 0.5 - 1.0, c[i].y * 2.0 - 1.0, 0.0, 1.0);",
				"}",
				"@fragment fn fs() -> @location(0) vec4<f32> { return vec4<f32>(1.0, 0.0, 0.0, 1.0); }",
			],
			"\n",
		),
		vertex: "vs",
		fragment: "fs",
		buffers: [],
		groups: [[{ binding: 0, stages: VertexStage, kind: Storage({ stride: 4 }) }]],
		topology: Triangles,
		cull: None,
		depth: NoDepth,
		color_targets: [{ format: Rgba8, blend: Replace }],
	}

	Kit : {
		k : RenderPage.Kit,
		args : GpuDevice.Buffer,
		marks : GpuDevice.Buffer,
		indices : GpuDevice.Buffer,
		write : Gpu.Pipeline,
		number : Gpu.Pipeline,
		draw : Render.Pipeline,
		set : Render.BindGroup,
	}

	kit! : Io(Model) => Try(Kit, GpuDevice.Error)
	kit! = |io| {
		k = RenderPage.kit!(io)?
		args = k.gpu.buffer!({ size: 68, usage: [Storage, Indirect], owner: App })?
		marks = k.gpu.buffer!({ size: 16, usage: [Storage], owner: App })?
		# Six indices that draw nothing, then 12 to 17.
		indices = k.device.upload!({ usage: [Index], owner: App }, RenderPage.u32s([0, 0, 0, 0x000D_000C, 0x000F_000E, 0x0011_0010]))?
		write = k.gpu.pipeline!(arguments)?
		number = k.gpu.pipeline!(mark)?
		draw = k.render.pipeline!(columns)?
		set = k.render.bind_group!(draw, 0, [Buf(marks, 0, 0)])?
		Ok({ k, args, marks, indices, write, number, draw, set })
	}

	# A pass over the black picture with the pipeline and its bind group: the next command is 3.
	start : Kit -> Encoder
	start = |x|
		Encoder.new({})
		.begin_pass(Image(x.k.target), RenderPage.black, NoDepth)
		.pipeline(x.draw)
		.bind_group(0, x.set, [])

	row! : Kit, Encoder => Try(Str, GpuDevice.Error)
	row! = |x, e| RenderPage.shot!(x.k, e.end_pass(), [0, 1, 2, 3])

	indirect! : Io(Model) => Try(Str, GpuDevice.Error)
	indirect! = |io| {
		x = kit!(io)?
		limits = x.k.gpu.limits!()?
		made =
			Encoder.new({})
			.dispatch(x.write, 1, 1)
			.bind(x.args.id)
			.dispatch_indirect(x.number, x.args, 16, 1)
			.bind_at(x.marks.id, 0, 0)
			.read_buffer(x.marks, 0, 16, { tag: 1, stamp: 0 })
		answers = x.k.gpu.submit!(made)?
		numbers = answers.fold([], |acc, a| acc.concat([0, 4, 8, 12].map(|i| answers.u32_at(a.at + i).to_str())))
		storage = row!(x, start(x).draw({ vertices: 6, instances: 2 }))?
		drawn = row!(x, start(x).draw_indirect(x.args, 32))?
		indexed = row!(x, start(x).index_buffer(x.indices, Index16, 0).draw_indexed_indirect(x.args, 48))?
		Ok("limit ${if (limits.indirect) "yes" else "no"}; dispatched ${Str.join_with(numbers, ",")}; storage ${storage}; draw ${drawn}; indexed ${indexed}")
	}

	errors! : Io(Model) => Try(Str, GpuDevice.Error)
	errors! = |io| {
		x = kit!(io)?
		plain = x.k.gpu.buffer!({ size: 32, usage: [Storage], owner: App })?
		small = x.k.gpu.buffer!({ size: 32, usage: [Storage, Indirect], owner: App })?
		head! = |e| RenderPage.head!(x.k, e)
		# Command 0 of a list, with the marks as the one entry.
		dispatch! = |args, offset| head!(Encoder.new({}).dispatch_indirect(x.number, args, offset, 1).bind_at(x.marks.id, 0, 0))
		usage = dispatch!(plain, 0)
		align = dispatch!(small, 2)
		past = dispatch!(small, 24)
		last = dispatch!(small, 20)
		stale = dispatch!({ id: 99999, len: 32 }, 0)
		own = head!(Encoder.new({}).dispatch_indirect(x.number, small, 0, 1).bind_at(small.id, 0, 0))
		inside = head!(start(x).dispatch_indirect(x.number, small, 0, 1).bind_at(x.marks.id, 0, 0).end_pass())
		draw! = |args, offset| head!(start(x).draw_indirect(args, offset).end_pass())
		draw_usage = draw!(plain, 0)
		draw_align = draw!(small, 2)
		draw_past = draw!(small, 20)
		draw_last = draw!(small, 16)
		outside = head!(Encoder.new({}).draw_indirect(small, 0))
		indexed! = |args, offset| head!(start(x).index_buffer(x.indices, Index16, 0).draw_indexed_indirect(args, offset).end_pass())
		indexed_usage = indexed!(plain, 0)
		indexed_align = indexed!(small, 2)
		indexed_past = indexed!(small, 16)
		indexed_last = indexed!(small, 12)
		Ok("dispatch usage ${usage}, offset ${align}, past ${past}, last ${last}, stale ${stale}, own ${own}, in pass ${inside}; draw usage ${draw_usage}, offset ${draw_align}, past ${draw_past}, last ${draw_last}, outside ${outside}; indexed usage ${indexed_usage}, offset ${indexed_align}, past ${indexed_past}, last ${indexed_last}")
	}

	view : View(Model)
	view =
		el(
			"main",
			[],
			[
				RenderPage.button(
					"indirect",
					|m, ctx| {
						ctx.run!(|io| RenderPage.group!(io, indirect!))
						m
					},
				),
				RenderPage.button(
					"errors",
					|m, ctx| {
						ctx.run!(|io| RenderPage.group!(io, errors!))
						m
					},
				),
				el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
			],
		)
}
