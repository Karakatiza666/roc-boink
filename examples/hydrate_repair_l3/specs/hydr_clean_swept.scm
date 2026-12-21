; JF3 (J0), HY1 (A2, A5): a server `value="a"` that the view does not give, which the user did
; not touch, is not dirty: dirtiness is decided before the sweep. The sweep removes it, so the field
; is empty, and nothing is delivered.
(test "hydration: a swept value the user did not touch is not delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#plain") "plain")
    (only web (host page-script "cleanSwept"))
    (expect-value (css "#plain") "a")
    (only web (host release-boot))
    (expect-same-node (css "#plain") "plain")
    (expect-no-attr (css "#plain") "value")
    (expect-value (css "#plain") "")
    (expect-text (css "#log") "")
    (expect-law)))
