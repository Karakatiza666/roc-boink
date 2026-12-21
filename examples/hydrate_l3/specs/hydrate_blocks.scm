; Hydration on examples/hydrate_l3/ (was tests/e2e/hydrate_l3_test.roc; hydrate.scm checks the
; responses, the adoption, an item's click and the name field): the page holds the static
; render of the view (scripts/prerender.mjs); the runtime adopts those nodes. Here: the
; style element's rule with `>` applies (its raw text is served as it is), and blocks that
; mount, move and go after the adoption, where a new block goes before the anchor that
; hydration added, also after the items move; the adopted elements still in the view stay
; the same nodes. tests/e2e/hydrate_l3_test.roc keeps the checks of single text nodes and
; of the style element's text.
(test "hydrate: blocks mount, move and go after the adoption"
  (setup
    (page "/hydrate_l3/")
    (hosts web))
  (steps
    (mark-node (css "#hello") "hello")
    (mark-node (css "#pair") "pair")
    (mark-node (css "#name") "name")
    (mark-node (css "#add") "add")
    (mark-node (css "#a") "a")
    (expect-hydrated)
    (expect-count (css "*") 37)
    (expect-text (css "#hello") "Hello, Ada!")
    (expect-text (css "#pair") "Adaa<&>")
    (expect-count (css "li:not(#none)") 3)
    (expect-text (css "li:not(#none)" :nth 0) "i0: 0+t0")
    (expect-text (css "li:not(#none)" :nth 1) "i1: 0+t1")
    (expect-text (css "li:not(#none)" :nth 2) "i2: 0+t2")
    (expect-css (css "#ticks") color "rgb(1, 2, 3)")
    (click (css "li:nth-child(2) .inc"))
    (expect-text (css "li:not(#none)" :nth 1) "i1: 1+t1")
    (click (css "#add"))
    (expect-count (css "li:not(#none)") 4)
    (expect-text (css "li:not(#none)" :nth 0) "i0: 0+t0")
    (expect-text (css "li:not(#none)" :nth 1) "i1: 1+t1")
    (expect-text (css "li:not(#none)" :nth 2) "i2: 0+t2")
    (expect-text (css "li:not(#none)" :nth 3) "i3: 0+t3")
    (expect-count (css "#tab > tbody > tr") 4)
    (expect-text (css "#tab") "i0i1i2i3")
    (click (css "#toggle"))
    (expect-text (css "#off") "off")
    (click (css "#mode"))
    (expect-text (css "#branch") "mode b, 4 items")
    (click (css "#a"))
    (expect-text (css "#a") "a=1")
    (click (css "#reverse"))
    (click (css "#toggle"))
    (click (css "#toggle"))
    (expect-attr (css "ul > :first-child") id "none")
    (expect-same-node (css "#hello") "hello")
    (expect-same-node (css "#pair") "pair")
    (expect-same-node (css "#name") "name")
    (expect-same-node (css "#add") "add")
    (expect-same-node (css "#a") "a")
    (expect-law)))
