# Routes on DVUI

A routed app in a window. boink makes the router from the `routes/` tree:

- `routes/Layout.boink`: the window, the navigation buttons and a count that stays.
- `routes/Page.boink`: the URL `/`.
- `routes/about/Page.boink`: `/about`, with a window title.
- `routes/posts/[id=U64]/Page.boink`: `/posts/7`, with its own count.
- `routes/[...path]/Page.boink`: each other URL.

Run it in this directory:

    boink dev app.roc

The first argument of the app is the start URL (`/about`). With none it is `/`.

Back and Forward: Alt+Left and Alt+Right, or the mouse buttons 4 and 5.
