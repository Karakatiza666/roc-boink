; The same-page fragment links of the web router host (F1, B1; platforms/web/www/router.js, the app of
; router.scm). A fragment link of the same page is left to the browser: the page scrolls to the
; target and stays there, the entry gets an index of its own (a push for the app), Back restores
; the scroll of the entry it left, Forward the scroll of the fragment entry, a fragment with no
; element changes the URL and nothing else, and an address typed after `#` is an entry too.
(test "router: fragment links, Back and Forward"
  (setup
    (app "tests/spec/router/app.roc")
    (hosts web)
    (bare))
  (steps
    (size 800 600)
    (expect-text (css "#where") "/router?early=1 at 0")
    (click (css "#about"))
    (click (css "#slash"))
    (expect-text (css "#where") "/router/slash at 2")
    (click (css "#jump"))
    (expect-current-location "/router/slash#frag")
    (expect-text (css "#where") "/router/slash#frag at 3")
    (expect-scroll 0 1500)
    (advance 16)
    (expect-scroll 0 1500)
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (expect-scroll 0 0)
    (forward)
    (expect-text (css "#where") "/router/slash#frag at 3")
    (expect-scroll 0 1500)
    ; The browser owns the move: with a smooth page it is not at the target at once, and gets there.
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (only web (host smooth))
    (only web (host click-smooth "#jump" 1500))
    (expect-scroll 0 1500)
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (expect-scroll 0 0)
    ; A fragment with no element: the URL and the index change, the scroll does not.
    (click (css "#nomatch"))
    (expect-current-location "/router/slash#nothing")
    (expect-text (css "#where") "/router/slash#nothing at 3")
    (expect-scroll 0 0)
    ; An address typed after `#`: an entry of its own, and Back goes to the one before.
    (only web (host set-hash "frag"))
    (expect-text (css "#where") "/router/slash#frag at 4")
    (expect-scroll 0 1500)
    (back)
    (expect-text (css "#where") "/router/slash#nothing at 3")
    (back)
    (expect-text (css "#where") "/router/slash at 2")
    (expect-scroll 0 0)
    (expect-law)))
