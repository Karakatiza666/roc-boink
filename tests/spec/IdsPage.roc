import core.Ctx
import core.GpuDevice
import core.Io
import core.Render
import RenderPage

# The page of tests/spec/specs/gpu_ids.scm: the numbers of GPU objects follow the order of the
# requests, not the order in which the host finishes them. A tape holds command lists with these
# numbers (core `Tape`). One call compiles three shapes, the first one far longer than the others.
IdsPage :: [].{
	Model : { out : Str }

	init! : Str, Ctx(Model) => Model
	init! = |_, _| { out: "" }

	log : Model -> Str
	log = |m| m.out

	# Many functions, so that this module compiles long after the small ones.
	long : Str
	long = {
		numbers = List.repeat({}, 300).map_with_index(|_, i| i.to_str())
		functions = numbers.map(|i| "fn step${i}(x : f32) -> f32 { return sin(x * ${i}.0) + cos(x); }")
		calls = numbers.map(|i| "v = step${i}(v);")
		Str.join_with(functions, "\n").concat("\n@vertex fn vs(@location(0) pos : vec3<f32>) -> @builtin(position) vec4<f32> { var v = pos.x; ${Str.join_with(calls, " ")} return vec4<f32>(v, pos.y, pos.z, 1.0); }\n@fragment fn fs() -> @location(0) vec4<f32> { return vec4<f32>(1.0); }")
	}

	make! : Io(Model) => Try({}, [Canceled])
	make! = |io| {
		out = match pipelines!(io) {
			Ok(line) => line
			Err(e) => GpuDevice.message(e)
		}
		io.write!(|m| { ..m, out })
		Ok({})
	}
}

pipelines! : Io(IdsPage.Model) => Try(Str, GpuDevice.Error)
pipelines! = |io| {
	device = GpuDevice.open!(io)?
	_ = device.target!("board")?
	shape = { ..RenderPage.flat_shape(Bool.False), color_targets: [{ format: Screen, blend: Replace }] }
	made = Render.on(device).pipelines!([{ ..shape, source: IdsPage.long }, shape, { ..shape, source: RenderPage.flat.concat("\n// last") }])?
	ids = made.map(|p| p.id)
	first = ids.first() ?? 0
	Ok("numbers from the first: ${Str.join_with(ids.map(|id| (id - first).to_str()), " ")}")
}
