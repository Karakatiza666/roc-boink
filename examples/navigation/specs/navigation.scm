; The navigation app (examples/navigation/app.roc; was tests/e2e/navigation_test.roc) with the
; real History API: replace_url! keeps the history entry, push_url! adds one, the browser's
; Back fires popstate for on_url_change, and navigate! loads the page again, where init!
; reads the query from current_url! (?reloaded=1 has none). The spec starts at
; /navigation/, so the page load stays on serve.mjs's page. The runner's `back` goes back
; only over entries it made, so the first step is a `navigate` of the start location (one
; entry, one url turn with no query); the app's push_url! entry is then the one `back`
; leaves. Web only: native has no page load. navigation_deep_link.scm opens a query.
(test "navigation: replace, push, back and a page load"
  (setup
    (app "examples/navigation/app.roc")
    (initial-location "/navigation/")
    (hosts web))
  (steps
    (navigate "/navigation/")
    (fill (css "#search") "first")
    (fill (css "#search") "hats on")
    (expect-current-location "/navigation/?q=hats%20on")
    (click (css "#push"))
    (expect-current-location "/navigation/?demo=push")
    (expect-text (css "#query") "Current query: hats on")
    (fill (css "#search") "second")
    (expect-current-location "/navigation/?q=second")
    (back)
    (expect-text (css "#query") "Current query: hats on")
    (expect-current-location "/navigation/?q=hats%20on")
    (expect-law)
    (click (css "#reload"))
    (expect-text (css "#query") "Current query:")
    (expect-current-location "/navigation/?reloaded=1")))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
