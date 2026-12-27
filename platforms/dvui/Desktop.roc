import core.Io
import Host

## The desktop around the app (DESIGN.md "Batch 3C"): open a URL or a file in
## its default app, show a notification, read an environment variable; hand the
## app's compiled-in images and fonts to the platform.
Desktop :: [].{

	## Hand images and fonts compiled into the app to the platform, so the view can
	## show them (`Dvui.image(logo, [])`, `Dvui.font_face("Brand", brand)`). Call it
	## in `init!` with every asset the view uses; a task may add more at run time.
	## An asset with the name of one already added replaces it. The host copies the
	## bytes once; nothing is read from the file system
	## (DESIGN.md "Desktop: embedded assets, accessibility").
	##
	##     import "assets/logo.png" as logo_png : List(U8)
	##     logo = Asset.from_bytes("logo", logo_png)
	##     init! = |_, _| {
	##         Desktop.add_assets!([logo])
	##         { count: 0 }
	##     }
	add_assets! : List(a) => {} where [a.name : a -> Str, a.bytes : a -> List(U8)]
	add_assets! = |assets| {
		for asset in assets {
			_ = Host.call!(48, 0, asset.name(), asset.bytes())
		}
	}

	## Open `target` (a URL, or a file path) in its default app: `xdg-open` on Linux, `open` on
	## macOS, `rundll32 url.dll,FileProtocolHandler` on Windows.
	## Waits until the opener has handed it over. A target that starts with `-` is not opened:
	## `OpenFailed`, as `xdg-open` would read it as an option (write `./-name` for such a file).
	open! : Io(s), Str => Try({}, [OpenFailed(Str), Canceled])
	open! = |io, target| launched(io.op!(45, 0, target, []))

	## Show a desktop notification: `notify-send` on Linux, `osascript` on macOS. Windows has no
	## notifications here: the call is
	## `OpenFailed("desktop notifications are not supported on Windows")`.
	notify! : Io(s), Str, Str => Try({}, [OpenFailed(Str), Canceled])
	notify! = |io, title, body| launched(io.op!(46, 0, "${title}\u(0)${body}", []))

	## An environment variable.
	env! : Io(s), Str => Try(Str, [NotSet])
	env! = |io, name| {
		r = io.op!(47, 0, name, [])
		if (r.status == 200) Ok(r.text) else Err(NotSet)
	}
}

launched : Io.Answer -> Try({}, [OpenFailed(Str), Canceled])
launched = |r|
	match r.status {
		200 if r.num.to_u32_wrap() == 0 => Ok({})
		200 => Err(OpenFailed("exit code ${r.num.to_u32_wrap().to_str()}"))
		2 => Err(Canceled)
		_ => Err(OpenFailed(r.text))
	}
