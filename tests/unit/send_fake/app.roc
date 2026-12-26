# Code that sends command lists, on a CPU fake of a GPU handle (FakeGpu.roc), and the same
# code type-checked against `core.Gpu` (tests/mandelbrot/run.sh).
app [run!] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../mandelbrot/platform/main.roc",
}

import pf.Host
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import FakeGpu

# What a package asks of its handle: two lists in flight, waited for out of order, then one
# list with `submit!`. Each adds 1 to buffer 0 and reads it.
three! : g, Encoder.Pipeline, U64 => Try(List((U32, List(U8))), err)
	where [
		g.send! : g, Encoder, { ahead : U32 } => Try(sent, err),
		g.wait! : g, sent => Try({ arrivals : Frame.Arrivals, busy_ns : U64, exact : Bool }, err),
		g.submit! : g, Encoder => Try(Frame.Arrivals, err),
	]
three! = |gpu, pipeline, buffer| {
	list = |tag|
		Encoder.new({})
		.dispatch(pipeline, 1, 1)
		.bind(buffer)
		.read_buffer({ id: buffer, len: 2 }, 0, 2, { tag, stamp: 0 })
	first = gpu.send!(list(1), { ahead: 2 })?
	second = gpu.send!(list(2), { ahead: 2 })?
	b = gpu.wait!(second)?
	a = gpu.wait!(first)?
	c = gpu.submit!(list(3))?
	Ok(read(a.arrivals).concat(read(b.arrivals)).concat(read(c)))
}

read : Frame.Arrivals -> List((U32, List(U8)))
read = |all| all.fold([], |acc, a| acc.append((a.tag, all.copy_into(a.at, a.len, List.repeat(0, a.len.to_u64()), 0))))

# Never called: `core.Gpu` has the methods that `three!` asks for.
real! : Gpu(s), Encoder.Pipeline => Try(List((U32, List(U8))), GpuDevice.Error)
real! = |gpu, pipeline| three!(gpu, pipeline, 0)

run! : () => Str
run! = || {
	gpu = FakeGpu.start!([[10, 20]])
	got = three!(gpu, { id: 0 }, 0)
	gone = gpu.wait!({ id: 1 })
	lost = match gone {
		Err(Invalid(_)) => Bool.True
		_ => Bool.False
	}
	match got {
		Ok(reads) if reads == [(1, [11, 21]), (2, [12, 22]), (3, [13, 23])] and lost => "send_fake: ok\n"
		_ => "send_fake: FAIL ${Str.inspect(got)}\n"
	}
}
