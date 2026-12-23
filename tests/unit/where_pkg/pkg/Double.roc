## Upload, one dispatch over a buffer and a surface, one read, one frame.
Double :: [].{

	Kernel : { bindings : List({ access : [Read, ReadWrite, Surface], slot : U32, stride : U32 }), contract : U32, entry : Str, source : Str, workgroup : U32 }

	g.Compute(p, b, sf, t, e) :
		where [
			g.upload! : g, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]), owner : [Task, App, Surface(sf)] }, List(U8) => Try(b, [Canceled, ..e]),
			g.pipeline! : g, Double.Kernel => Try(p, [Canceled, ..e]),
			g.dispatch! : g, p, List([Buf(b), Tex(t), Surf(sf)]), U32 => Try({}, [Canceled, ..e]),
			g.read! : g, b, U64, U64 => Try(List(U8), [Canceled, ..e]),
			g.frame! : g, sf => Try({}, [Canceled, ..e]),
		]

	double_all! : g, sf, Double.Kernel, List(U8) => Try(List(U8), [Canceled, ..e])
		where [g.Compute(p, b, sf, t, e)]
	double_all! = |gpu, surface, kernel, bytes| {
		input = gpu.upload!({ usage: [Storage, CopySrc], owner: Task }, bytes)?
		pipeline = gpu.pipeline!(kernel)?
		gpu.dispatch!(pipeline, [Buf(input), Surf(surface)], (bytes.len() // 4).to_u32_wrap())?
		gpu.frame!(surface)?
		gpu.read!(input, 0, bytes.len())
	}
}
