; The web router host (RT4, platforms/web/www/router.js; tests/spec/router/app.roc). The app
; starts under the base "/router", so the router drops the trailing slash of the page's URL,
; and its `init!` sends a command before the add-on has loaded (it waits, then runs). A link
; click is a push with the index, a pushed href with a trailing slash loses it, a `javascript:`
; URL is refused, a new route starts at the top, and Back restores the offsets of its entry, the
; window's and those of the element with data-boink-scroll (the marker at the end of the box). A
; new page is announced in the aria-live region (the title). Hash URLs (the app switches with a
; second Router.start!): a `#/route` link is a push with the route in the fragment, a `#fragment`
; link keeps the route and adds the fragment. View transitions and the file: rule are not
; exercised here (the first needs a browser with startViewTransition, the second a file: page).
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
    (only web (host expect live "Boink"))
    (click (css "#slash"))
    (expect-current-location "/router/slash")
    (expect-text (css "#where") "/router/slash at 2")
    (click (css "#push-js"))
    (click (css "#push-x"))
    (expect-text (css "#where") "/router/x?n=1 at 3")
    (expect-document-title "Boink")
    (press (css "#box") "End")
    (press (css "#where") "End")
    (expect-scroll 0 2400)
    (expect-rect (css "#mark") 0 -2300 20 20)
    (click (css "#deep"))
    (expect-text (css "#where") "/router/deep at 4")
    (expect-scroll 0 0)
    (press (css "#box") "Home")
    (wait 400)
    (expect-rect (css "#mark") 0 1000 20 20)
    (back)
    (expect-text (css "#where") "/router/x?n=1 at 3")
    (expect-scroll 0 2400)
    (expect-rect (css "#mark") 0 -2300 20 20)
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (click (css "#hash"))
    (click (css "#h1"))
    (expect-text (css "#where") "/h1 at 3")
    (expect-current-location "/router/slash#/h1")
    (click (css "#intro"))
    (expect-text (css "#where") "/h1#intro at 4")
    (expect-current-location "/router/slash#/h1#intro")
    (back)
    (expect-text (css "#where") "/h1 at 3")
    ; NV10: a browser cannot write its history, so a reset replaces the entry with the last URL.
    (click (css "#reset"))
    (expect-text (css "#where") "/last at 3")
    ; The entry before has no fragment: in Hash mode that is the route "/".
    (back)
    (expect-text (css "#where") "/ at 2")
    (expect-law)))
