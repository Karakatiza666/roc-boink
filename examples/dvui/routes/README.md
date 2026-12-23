# Routes on DVUI

A routed app in a window. boink makes the router from the `routes/` tree:

- `routes/Layout.boink`: the window, the navigation buttons and a count that stays.
- `routes/Page.boink`: the URL `/`.
- `routes/about/Page.boink`: `/about`, with a window title.
- `routes/posts/[id=U64]/Page.boink`: `/posts/7`, with its own count.
- `routes/[...path]/Page.boink`: each other URL.

Its header names the platform of this checkout. To run it with `boink dev`, put the release URLs that `boink new --platform=dvui` writes in the header. `tools/zig/zig build dvui-tpl` runs `routes.txt` on the headless host.

The first argument of the app is the start URL (`/about`). With none it is `/`.

Back and Forward: Alt+Left and Alt+Right, or the mouse buttons 4 and 5.
