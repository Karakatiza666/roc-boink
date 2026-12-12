; The web router host (RT4, platforms/web/www/router.js; tests/spec/router/app.roc). The app
; starts under the base "/router", so the router drops the trailing slash of the page's URL,
; and its `init!` sends a command before the add-on has loaded (it waits, then runs). A link
; click is a push with the index, a pushed href with a trailing slash loses it, a `javascript:`
; URL is refused, a new route starts at the top, and Back restores the offsets of its entry.
(test "router: links, the entry index, refused URLs and scroll"
  (setup
    (app "tests/spec/router/app.roc")
    (hosts web)
    (bare))
  (steps
    (size 800 600)
    (expect-current-location "/router?early=1")
    (expect-text (css "#where") "/router?early=1 at 0")
    (click (css "#about"))
    (expect-current-location "/router/about")
    (expect-text (css "#where") "/router/about at 1")
    (click (css "#slash"))
    (expect-current-location "/router/slash")
    (expect-text (css "#where") "/router/slash at 2")
    (click (css "#push-js"))
    (click (css "#push-x"))
    (expect-text (css "#where") "/router/x?n=1 at 3")
    (expect-document-title "Boink")
    (press (css "#where") "End")
    (expect-scroll 0 2400)
    (click (css "#deep"))
    (expect-text (css "#where") "/router/deep at 4")
    (expect-scroll 0 0)
    (back)
    (expect-text (css "#where") "/router/x?n=1 at 3")
    (expect-scroll 0 2400)
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (expect-law)))
