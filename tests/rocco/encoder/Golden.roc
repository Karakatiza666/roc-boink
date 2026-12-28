import core.Encoder
import core.GpuDevice
import stage.Stage

## A frame of `stage` and the same frame written with `Encoder`.
Golden :: [].{

	## The frame, with the handles 1 to 9 for the objects of the stage.
	frame : Stage.Config -> List(U8)
	frame = |config|
		Stage.new(config)
			.install({ ..Stage.no_parts, target: 1, frame: 6, view_group: 7, records: 9 })
			.turn()
			.begin(Field({ width: 640, height: 360 }), { width: 1280, height: 720, scale: 2 })
			.write({ buffer: 20, offset: 64 }, |b| b.two(1, 2).f32(3))
			.records(Encoder.new({}).post(5, 8, [1, 2, 3, 4]).bytes())
			.draw(Opaque, |d| d.pipeline(30).group(1, 31).vertices(0, { buffer: 32, offset: 8 }).indices({ buffer: 33, offset: 0 }, Index32).draw_indexed({ indices: 6, instances: 2, first_index: 3, base_vertex: -1, first_instance: 4 }))
			.draw(Opaque, |d| d.draw_indexed_indirect({ args: 34, offset: 20 }))
			.draw(Screen, |d| d.pipeline(35).draw({ vertices: 4, instances: 5, first_vertex: 6, first_instance: 7 }))
			.finish()
			.commands()
}

buffer : U64 -> GpuDevice.Buffer
buffer = |id| { id, len: 0 }

pipeline : U64 -> Encoder.RenderPipeline
pipeline = |id| { id: id }

group : U64 -> Encoder.BindGroup
group = |id| { id: id }

# The bytes of the first write into a buffer.
written : List(U8), U64 -> List(U8)
written = |list, id|
	Encoder.new({}).padded(list.drop_first(4)).fold(
		[],
		|found, r|
			match r {
				WriteBuffer(w) => if (w.buffer == id and found.is_empty()) w.data else found
				_ => found
			},
	)

# A write with the length in a word of its own. `stage` writes this form, because it does not
# know the length at the start. `Encoder.write_buffer` writes the short form when it fits.
long_write : Encoder, U32, U32, List(U8) -> Encoder
long_write = |e, id, offset, data| e.u32(0x0201).u32(6 + data.len().to_u32_wrap() // 4).u32(id).u32(offset).u32(0).u32(data.len().to_u32_wrap()).padded(data)

rest : Encoder, Stage.Config -> Encoder
rest = |e, config| {
	surface : GpuDevice.Surface
	surface = { id: 1, width: 1280, height: 720, mode: Target }
	e
		.post(5, 8, [1, 2, 3, 4])
		.begin_pass(Screen(surface), Clear(config.clear), NoDepth)
		.bind_group(0, group(7), [0])
		.pipeline(pipeline(30))
		.bind_group(1, group(31), [])
		.vertex_buffer(0, buffer(32), 8)
		.index_buffer(buffer(33), Index32, 0)
		.draw_indexed({ indices: 6, instances: 2, first_index: 3, base_vertex: -1, first_instance: 4 })
		.draw_indexed_indirect(buffer(34), 20)
		.bind_group(0, group(7), [256])
		.pipeline(pipeline(35))
		.draw({ vertices: 4, instances: 5, first_vertex: 6, first_instance: 7 })
		.end_pass()
}

expect {
	config = { ..Stage.flat, frame_bytes: 4096, clear: { r: 0.25, g: 0.5, b: 0.75, a: 1 } }
	list = Golden.frame(config)
	views = written(list, 6)
	same = Encoder.new({})
		|> long_write(6, 0, views)
		|> long_write(20, 64, [1, 0, 0, 0, 2, 0, 0, 0, 0, 0, 64, 64])
		|> rest(config)
	views.len() == 512 and list == same.bytes()
}
