# The `where` fixture across a package boundary, on a CPU fake handle
# (scripts/gpu-packages-test.sh): the fake's methods have the shapes of `core.Gpu`'s, its
# buffer and surface types are its own, and the package never names them.
app [run!] {
	double: "pkg/main.roc",
	pf: platform "../../mandelbrot/platform/main.roc",
}

import pf.Host
import double.Double
import Handle

run! : () => Str
run! = || {
	Host.cell_put!(0, Box.box(Handle.empty))
	gpu = Handle.on({})
	kernel = { contract: 1, source: "double", entry: "main", workgroup: 64, bindings: [] }
	got = Double.double_all!(gpu, Handle.surface(7), kernel, [1, 0, 0, 0, 200, 0, 0, 0])
	line = match got {
		Ok(bytes) => Str.inspect(bytes)
		Err(_) => "error"
	}
	log = Handle.log!({})
	if line == "[2, 0, 0, 0, 144, 1, 0, 0]" and log == ["upload 8 task", "pipeline double", "dispatch double 2 surface 7", "frame 7", "read 8"] {
		"where_pkg: ok\n"
	} else {
		"where_pkg: FAIL ${line} ${Str.inspect(log)}\n"
	}
}
