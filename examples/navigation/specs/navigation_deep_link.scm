; A deep link of the navigation app (examples/navigation/app.roc; was the end of
; tests/e2e/navigation_test.roc): the page opened with a query, as serve.mjs serves it;
; init! reads the query of the URL it starts with.
(test "navigation: init! reads the query of a deep link"
  (setup
    (page "/navigation/?q=deep%20link")
    (hosts web))
  (steps
    (expect-text (css "#query") "Current query: deep link")
    (expect-current-location "/navigation/?q=deep%20link")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
