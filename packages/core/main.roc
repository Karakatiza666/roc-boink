## Boink core (layer 2): the view IR (`View`) and its meaning (the
## static render), typed lifting (`Lift`, `Lens`), effects (`Ctx`, `Cmd`, `Await`),
## the model kept over a rebuild in dev mode (`Ctx.Keep`),
## the clipboard, the microphone and camera and message authentication (`Clipboard`, `Media`, `Hmac`), the system around the app (`Os`: open, environment, announce) and child processes (`Process`),
## what an app may do (`Grant`, the `grants` of an `App`),
## notifications (`Notify`), printing and PDF (`Print`),
## JS effects of a web app (`Js`), the formats of the user's region (`Region`), SQLite (`Sqlite`), TCP and TLS (`Tcp`), folders, remembered files and app files (`Files`), jobs off the UI thread (`Worker`), the GPU command list (`Encoder`) and the frame loop of a game (`Frame`), tasks (`Io`, `Remote`, task nodes in `View`, the writers of a task `Writer`),
## the hole and handler shapes (`Out`, `Attr`), the spec text all animation engines share (`AnimSpec`), values that move (`Motion`), a play head on a time line (`Timeline`), the text and undo steps of a code editor (`Editor`), the lowering of a view to flat
## template ops for a host (`Template`) and the test backend (`TestHost`).
## No platform dependency; `Codec.msgpack` uses the package roc-msgpack (`msgpack`, by its release URL).
## The platform and the `Html` package depend on it,
## and an app uses the same URL, so all see one nominal `View` type.
## Release name `roc-boink-core`; apps import it as `core`.
package
	[AnimSpec, App, Asset, Attr, Audio, Await, Bind, Clipboard, Cmd, Codec, Controls, Ctx, Editor, Encoder, Facts, Files, Form, FormUrl, Frame, Gpu, GpuDevice, Grant, Hmac, Http, Input, Io, Js, Lazy, Lens, Lift, Loaded, Media, Motion, Notify, Os, Out, Print, Process, Region, Remote, Render, Router, Saves, Sqlite, Stored, Tape, Tcp, Template, TestHost, TextRaster, Timeline, View, Worker, Writer]
	{
		msgpack: "https://github.com/Karakatiza666/roc-msgpack/releases/download/0.2.0/E6yMhatM66Dj56HTe7vbwK8dFng3hW2DaT8PmB3Z11Mk.tar.zst",
		roc: "nightly-2026-12-28-23ebd0a",
	}
