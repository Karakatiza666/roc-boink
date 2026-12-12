; The navigation app (examples/navigation/app.roc; was tests/e2e/navigation_test.roc) with the
; programmatic `Router`: `Router.replace!` keeps the history entry, `Router.push!` adds one, the
; host answers each with its event on the port `boink.nav` (and `back` with a `pop`), and
; `Router.load!` loads another page. `back` goes back only over entries the runner made, so the
; app's push is the entry it leaves. The query is typed: `Router.search` reads `?q=`.
; Native only: the browser's host of the router answers the same events there.
; navigation_deep_link.scm opens a query on the web.
(test "navigation: replace, push, back and a page load"
  (setup
    (app "examples/navigation/app.roc")
    (initial-location "/navigation/")
    (hosts native))
  (steps
    (fill (css "#search") "first")
    (fill (css "#search") "hats on")
    (expect-current-location "/navigation/?q=hats+on")
    (expect-text (css "#query") "Current query: hats on")
    (click (css "#push"))
    (expect-current-location "/navigation/?demo=push")
    (expect-text (css "#query") "Current query:")
    (fill (css "#search") "second")
    (expect-current-location "/navigation/?q=second")
    (expect-text (css "#query") "Current query: second")
    (back)
    (expect-text (css "#query") "Current query: hats on")
    (expect-current-location "/navigation/?q=hats+on")
    (expect-law)
    (click (css "#reload"))
    (expect-current-location "/navigation/?reloaded=1")))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
