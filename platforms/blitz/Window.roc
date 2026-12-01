import core.View
import core.Attr
import Host

## Windows (docs/gpu/blitz-design.md 5.3, milestone M6). A window is part of the
## view: `Window.window(attrs, content)` makes a `boink-window` element, and the
## platform shows each mounted one as an OS window with a document of its own.
## The first window mounted is the main window; content outside every window is
## shown there. Show a window with `Html.show` (or any branch) and unmount it to
## close it; unmounting the main window ends the app.
##
## The window manager's close button runs the window's `on_close` handler (the
## model decides: unmount the window to close it). Without one, closing the main
## window ends the app and closing another window does nothing (it stays open
## while it is mounted).
##
## Each window is a document of its own: put the stylesheets a window needs
## (`Html.el("style", ...)`) inside its content; CSS outside a window does not
## reach it.
##
## Attributes are read whenever they change, so a title or size from the model
## (`title_of`, `Html.attr_of("width", ...)`) is live. Sizes are logical pixels.
## A position is a request: Wayland compositors place windows themselves.
##
## On the web, `boink-window` is an unknown element shown in place, so a view with
## windows still renders there.
##
##     view = Html.el("div", [], [
##         Window.window([Window.title("Notes"), Window.size(640, 480)], main_view),
##         Html.show(|m| m.prefs_open, Window.window([
##             Window.title("Preferences"),
##             Window.size(360, 240),
##             Window.on_close(|m| { ..m, prefs_open: Bool.False }),
##         ], prefs_view)),
##     ])
Window :: [].{

	## A window with `content`. The content goes in a slot (a `View.show` that
	## is always true), whose anchor the platform moves into the window's own
	## document.
	window : List(Attr(s)), View(s) -> View(s)
	window = |attrs, content| View.el("boink-window", attrs, [View.show(|_| Bool.True, content)])

	## The window's title, which also names the window for assistive technology. With no
	## `title` it is "Boink". An empty one leaves the window without a name, and when the
	## attribute goes away the window keeps its last title.
	title : Str -> Attr(s)
	title = |t| Static("title", t)

	## The window's title, from the model.
	title_of : (s -> Str) -> Attr(s)
	title_of = |f| Hole(11, "title", View.str_fn(f))

	## The size of the window's content area (logical px). A change resizes it.
	size : U32, U32 -> Attr(s)
	size = |w, h| Static("size", "${w.to_str()}x${h.to_str()}")

	## The smallest size the user can make the window.
	min_size : U32, U32 -> List(Attr(s))
	min_size = |w, h| [Static("min-width", w.to_str()), Static("min-height", h.to_str())]

	## The largest size the user can make the window.
	max_size : U32, U32 -> List(Attr(s))
	max_size = |w, h| [Static("max-width", w.to_str()), Static("max-height", h.to_str())]

	## Where the window's outer top-left corner should be (X11, Windows; ignored
	## by Wayland compositors).
	position : I32, I32 -> List(Attr(s))
	position = |x, y| [Static("x", x.to_str()), Static("y", y.to_str())]

	## Whether the user can resize the window (default: yes).
	resizable : Bool -> Attr(s)
	resizable = |on| Static("resizable", if (on) "true" else "false")

	## What the window manager's close button does: a model write.
	on_close : (s -> s) -> Attr(s)
	on_close = |k| On("close", 0, Pure(|s, _, _, _| k(s)))

	## Raise the window that shows the first element matching `selector` and
	## give it the keyboard focus (a `boink-window`'s own id names its window).
	## False when nothing matches. To move the focus to an element in another
	## window, `Ctx.focus!` does both.
	focus! : Str => Bool
	focus! = |selector| Host.call!(57, 0, selector, []).status == 200
}
