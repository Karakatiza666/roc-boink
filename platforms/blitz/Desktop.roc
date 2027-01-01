import core.Io
import core.Os
import Host

## The desktop around the app (DESIGN.md "Batch 3C"): open a URL or a file in
## its default app, show a notification, read an environment variable; hand the
## app's compiled-in images and fonts to the platform.
Desktop :: [].{

	## Hand images and fonts compiled into the app to the platform, so the view can
	## show them (`asset:name` URLs in `src` and in CSS `url()`). Call it
	## in `init!` with every asset the view uses; a task may add more at run time.
	## An asset with the name of one already added replaces it. The host copies the
	## bytes once; nothing is read from the file system
	## (DESIGN.md "Desktop: embedded assets, accessibility").
	##
	## An asset is a value of any type with the methods `name` and `bytes`, so the app
	## declares one, here in the module `Picture`:
	##
	##     Picture :: { label : Str, data : List(U8) }.{
	##         new : Str, List(U8) -> Picture
	##         new = |label, data| { label, data }
	##
	##         name : Picture -> Str
	##         name = |p| p.label
	##
	##         bytes : Picture -> List(U8)
	##         bytes = |p| p.data
	##     }
	##
	## Then, in the app:
	##
	##     import "assets/logo.png" as logo_png : List(U8)
	##     logo = Picture.new("logo", logo_png)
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
	## macOS, `ShellExecuteW` on Windows. The same as `core.Os.open!`.
	## Waits until the opener has handed it over: `Ok` when it ended with exit code 0, or still
	## runs after 5 s (it became the program that shows the target). What it started is on its
	## own: a cancel or the app's end drops only the wait. Any scheme: the choice is the app's (a
	## click on an `<a href>` opens only http, https and mailto). A target with a leading `-` is
	## `OpenFailed` on every system, as `xdg-open` would read it as an option: write `./-name`
	## for such a file.
	open! : Io(s), Str => Try({}, [OpenFailed(Str), NotGranted, Canceled])
	open! = |io, target| Os.open!(io, target)

	## Show a desktop notification: `notify-send` on Linux, `osascript` on macOS. The title and
	## the body are never options. Waits until that program ended; a cancel or the app's end
	## drops only the wait. Windows has no notifications here: the call is
	## `OpenFailed("desktop notifications are not supported on Windows")`.
	notify! : Io(s), Str, Str => Try({}, [OpenFailed(Str), Canceled])
	notify! = |io, title, body| launched(io.op!(46, 0, "${title}\u(0)${body}", []))

	## An environment variable. The same as `core.Os.env!`.
	env! : Io(s), Str => Try(Str, [NotSet, NotGranted])
	env! = |io, name| Os.env!(io, name)
}

launched : Io.Answer -> Try({}, [OpenFailed(Str), Canceled])
launched = |r|
	match r.status {
		200 if r.num.to_u32_wrap() == 0 => Ok({})
		200 => Err(OpenFailed("exit code ${r.num.to_u32_wrap().to_str()}"))
		2 => Err(Canceled)
		_ => Err(OpenFailed(r.text))
	}
