## Boink core (layer 2): the view IR (`View`) and its meaning (the
## static render), typed lifting (`Lift`, `Lens`), effects (`Ctx`, `Cmd`, `Await`),
## the model kept over a rebuild in dev mode (`Ctx.Keep`),
## jobs off the UI thread (`Worker`), the GPU command list (`Encoder`) and the frame loop of a game (`Frame`), tasks (`Io`, `Remote`, task nodes in `View`, the writers of a task `Writer`),
## the hole and handler shapes (`Out`, `Attr`), the spec text all animation engines share (`AnimSpec`), values that move (`Motion`), a play head on a time line (`Timeline`), the text and undo steps of a code editor (`Editor`), the lowering of a view to flat
## template ops for a host (`Template`) and the test backend (`TestHost`).
## No platform dependency; `Codec.msgpack` uses the package roc-msgpack (`msgpack`, by its release URL).
## The platform and the `Html` package depend on it,
## and an app uses the same URL, so all see one nominal `View` type.
## Release name `roc-boink-core`; apps import it as `core`.
package
	[AnimSpec, App, Asset, Attr, Audio, Await, Bind, Cmd, Codec, Controls, Ctx, Editor, Encoder, Facts, Form, FormUrl, Frame, Gpu, GpuDevice, Http, Input, Io, Js, Lazy, Lens, Lift, Loaded, Motion, Out, Remote, Render, Router, Saves, Stored, Tape, Template, TestHost, TextRaster, Timeline, View, Worker, Writer]
	{
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		roc: "nightly-2026-12-28-23ebd0a",
	}
