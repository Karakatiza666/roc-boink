; The catch-all page of the routed SSR example (rt-router.md 9): the server answers it with a
; 404 and the body of the page, and the browser hydrates it like any other (the title, the
; nodes, and the router's link back to the app).
(test "ssr not found: the 404 page hydrates"
  (setup
    (page "/nope/page?name=Zed")
    (hosts web))
  (steps
    (expect-status "/nope/page?name=Zed" 404)
    (expect-header "/nope/page?name=Zed" content-type "text/html; charset=utf-8")
    (expect-body-has "/nope/page?name=Zed" "<p id=\"not-found\">")
    (expect-body-has "/nope/page?name=Zed" "<title>Not found</title>")
    (expect-adopted)
    (expect-document-title "Not found")
    (expect-text (css "#hello") "Hello, Zed!")
    (expect-count (css "#not-found") 1)
    (click (css "#to-items"))
    (expect-current-location "/items/3")
    (expect-count (css "#items li") 3)
    (expect-count (css "#not-found") 0)))
