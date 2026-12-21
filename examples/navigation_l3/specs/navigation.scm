; The navigation app (examples/navigation_l3/app.roc; was tests/e2e/navigation_test.roc) with the
; programmatic `Router`: `Router.replace!` keeps the history entry, `Router.push!` adds one, the
; host answers each with its event on the port `boink.nav` (and `back` with a `pop`), and
; `Router.load!` loads another page. `back` goes back only over the app's own entries (the
; browser's history, which router.js reports with each entry's index). The query is typed: `Router.search` reads `?q=`.
; Native and web: the browser's host of the router (router.js) answers the same events there.
; navigation_deep_link.scm opens a query on the web (the page URL; the web only).
(test "navigation: replace, push, back and a page load"
  (setup
    (app "examples/navigation_l3/app.roc")
    (initial-location "/navigation_l3/")
    (hosts web native))
  (steps
    (fill (css "#search") "first")
    (fill (css "#search") "hats on")
    (expect-current-location "/navigation_l3/?q=hats+on")
    (expect-text (css "#query") "Current query: hats on")
    (click (css "#push"))
    (expect-current-location "/navigation_l3/?demo=push")
    (expect-text (css "#query") "Current query:")
    (fill (css "#search") "second")
    (expect-current-location "/navigation_l3/?q=second")
    (expect-text (css "#query") "Current query: second")
    (back)
    (expect-text (css "#query") "Current query: hats on")
    (expect-current-location "/navigation_l3/?q=hats+on")
    (expect-law)
    (click (css "#reload"))
    (expect-current-location "/navigation_l3/?reloaded=1")))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
